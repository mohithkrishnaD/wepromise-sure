# frozen_string_literal: true

require "json"
require "securerandom"
require "uri"

module IndianWealth
  # Splitwise-free local Friend & Trip expense splits ledger (receivables & payables),
  # keeping friends' shares separate from personal spending budgets and generating
  # ready-to-share UPI settlement summaries.
  class FriendSplits
    def self.all
      raw_list
    end

    def self.add!(description:, friend_name:, total_amount:, friend_share:, direction: "they_owe_me", friend_upi: nil, date: Date.today)
      list = raw_list
      entry = {
        "id" => SecureRandom.uuid,
        "description" => description.to_s.strip,
        "friend_name" => friend_name.to_s.strip,
        "total_amount" => total_amount.to_f.round(2),
        "friend_share" => friend_share.to_f.round(2),
        "direction" => %w[they_owe_me i_owe_them].include?(direction.to_s) ? direction.to_s : "they_owe_me",
        "friend_upi" => friend_upi.to_s.strip.presence,
        "date" => Date.parse(date.to_s).iso8601,
        "settled" => false
      }
      list << entry
      save_all!(list)
      entry
    end

    def self.settle!(id)
      list = raw_list
      item = list.find { |e| e["id"] == id.to_s }
      return nil unless item

      item["settled"] = true
      save_all!(list)
      item
    end

    def self.delete!(id)
      save_all!(raw_list.reject { |e| e["id"] == id.to_s })
    end

    # Computes simplified net balance per friend:
    # positive = friend owes you, negative = you owe friend.
    def self.net_balances(entries = all)
      totals = Hash.new { |h, k| h[k] = { name: k, net: 0.0, upi: nil } }
      Array(entries).each do |e|
        next if e["settled"]

        name = e["friend_name"].to_s.strip
        next if name.empty?

        amt = e["friend_share"].to_f
        signed = e["direction"] == "i_owe_them" ? -amt : amt
        totals[name][:net] = (totals[name][:net] + signed).round(2)
        totals[name][:upi] ||= e["friend_upi"]
      end

      totals.values.sort_by { |v| -v[:net].abs }
    end

    def self.upi_settlement_link(friend_name:, amount:, upi_id:, note: "Split settlement")
      return nil if upi_id.to_s.strip.empty? || amount.to_f <= 0

      params = URI.encode_www_form(
        pa: upi_id.to_s.strip,
        pn: friend_name.to_s.strip,
        am: format("%.2f", amount.to_f),
        cu: "INR",
        tn: note.to_s.strip
      )
      "upi://pay?#{params}"
    end

    def self.save_all!(list)
      Setting.indian_friend_splits_json = JSON.generate(list)
      list
    end

    def self.raw_list
      raw = Setting.indian_friend_splits_json.presence
      return [] if raw.blank?

      parsed = JSON.parse(raw)
      parsed.is_a?(Array) ? parsed : []
    rescue JSON::ParserError
      []
    end
  end
end
