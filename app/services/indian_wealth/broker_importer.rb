# frozen_string_literal: true

require "csv"

module IndianWealth
  # Parses Zerodha / Groww / Upstox tradebook & holdings CSV rows and computes
  # realized/unrealized STCG (< 365 days) vs LTCG (>= 365 days) equity buckets.
  class BrokerImporter
    def self.classify_holding_period(buy_date:, sell_date: Date.today, asset_class: :equity)
      bd = buy_date.is_a?(Date) ? buy_date : Date.parse(buy_date.to_s)
      sd = sell_date.is_a?(Date) ? sell_date : Date.parse(sell_date.to_s)
      days = (sd - bd).to_i
      threshold = asset_class.to_sym == :equity ? 365 : 730
      days >= threshold ? :ltcg : :stcg
    end

    def self.summarize_trades_csv(csv_text, as_of: Date.today)
      rows = CSV.parse(csv_text.to_s, headers: true)
      buckets = { stcg_gain: 0.0, ltcg_gain: 0.0, total_invested: 0.0, trades: [] }

      rows.each do |row|
        h = row.to_h.transform_keys { |k| k.to_s.strip.downcase }
        symbol = h["symbol"] || h["stock name"] || h["scrip"] || h["tradingsymbol"]
        next if symbol.blank?

        qty = (h["quantity"] || h["qty"] || 0).to_s.delete(",").to_f
        buy_price = (h["buy price"] || h["avg price"] || h["average price"] || h["price"] || 0).to_s.delete(",").to_f
        sell_price = (h["sell price"] || h["ltp"] || h["current price"] || buy_price).to_s.delete(",").to_f
        buy_date_str = h["buy date"] || h["trade date"] || h["order execution time"]
        sell_date_str = h["sell date"]
        next if qty <= 0 || buy_date_str.blank?

        buy_date = Date.parse(buy_date_str.to_s.slice(0, 10))
        sell_date = sell_date_str.present? ? Date.parse(sell_date_str.to_s.slice(0, 10)) : as_of
        invested = (qty * buy_price).round(2)
        gain = (qty * (sell_price - buy_price)).round(2)
        bucket = classify_holding_period(buy_date: buy_date, sell_date: sell_date)

        buckets[:total_invested] += invested
        if bucket == :ltcg
          buckets[:ltcg_gain] += gain
        else
          buckets[:stcg_gain] += gain
        end

        buckets[:trades] << {
          symbol: symbol.strip,
          quantity: qty,
          buy_date: buy_date,
          sell_date: sell_date,
          invested: invested,
          gain: gain,
          tax_bucket: bucket
        }
      rescue Date::Error
        next
      end

      buckets[:total_invested] = buckets[:total_invested].round(2)
      buckets[:stcg_gain] = buckets[:stcg_gain].round(2)
      buckets[:ltcg_gain] = buckets[:ltcg_gain].round(2)
      buckets
    end
  end
end
