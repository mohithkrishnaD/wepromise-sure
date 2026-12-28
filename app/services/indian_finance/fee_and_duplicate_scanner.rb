# frozen_string_literal: true

module IndianFinance
  # CRED-style local scanner for hidden card fees (annual fee, forex markup,
  # late fee, GST on EMI, finance charge), possible duplicate charges within 48h,
  # and 30% CIBIL card utilization guardrails.
  class FeeAndDuplicateScanner
    FEE_KEYWORDS = [
      /annual\s+fee/i,
      /membership\s+fee/i,
      /renewal\s+fee/i,
      /late\s+(?:payment\s+)?fee/i,
      /finance\s+charge/i,
      /interest\s+charge/i,
      /forex\s+(?:markup|fee|charge)/i,
      /currency\s+conversion/i,
      /overlimit\s+fee/i,
      /cash\s+advance\s+fee/i,
      /gst\s+on\s+emi/i,
      /processing\s+fee/i,
      /igst|cgst|sgst/i
    ].freeze

    def self.scan_transactions(transactions)
      txs = Array(transactions).map do |tx|
        {
          id: tx.respond_to?(:id) ? tx.id : (tx[:id] || tx["id"]),
          name: (tx.respond_to?(:name) ? tx.name : (tx[:name] || tx["name"])).to_s,
          amount: (tx.respond_to?(:amount) ? tx.amount : (tx[:amount] || tx["amount"])).to_f,
          date: parse_date(tx.respond_to?(:date) ? tx.date : (tx[:date] || tx["date"]))
        }
      end.select { |t| t[:date] }

      fees = txs.select do |t|
        t[:amount].negative? && FEE_KEYWORDS.any? { |re| t[:name].match?(re) }
      end

      duplicates = []
      sorted = txs.sort_by { |t| [ t[:date], t[:amount].round(2) ] }
      sorted.each_with_index do |item, idx|
        ((idx + 1)...sorted.size).each do |j|
          other = sorted[j]
          break if (other[:date] - item[:date]).to_i > 2
          next unless (other[:amount] - item[:amount]).abs < 0.01 && item[:amount].negative?

          same_name = item[:name].downcase.strip == other[:name].downcase.strip
          if same_name
            duplicates << { first: item, second: other }
          end
        end
      end

      {
        hidden_fees: fees,
        hidden_fees_total: fees.sum { |f| f[:amount].abs }.round(2),
        possible_duplicates: duplicates
      }
    end

    def self.card_utilization_alerts(card_snapshots, threshold_percent: 30.0)
      Array(card_snapshots).filter_map do |snap|
        pct = snap[:utilization_percent].to_f
        next unless snap[:credit_limit].to_f.positive? && pct >= threshold_percent

        {
          name: snap[:name],
          utilization_percent: pct,
          severity: pct >= 50.0 ? :high : :warning,
          message: "#{snap[:name]} is at #{pct}% limit utilization (recommended < #{threshold_percent.to_i}% for CIBIL)."
        }
      end
    end

    def self.parse_date(val)
      return val if val.is_a?(Date)
      return nil if val.to_s.strip.empty?

      Date.parse(val.to_s.slice(0, 10))
    rescue Date::Error
      nil
    end
  end
end
