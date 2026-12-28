# frozen_string_literal: true

require "json"
require "securerandom"

module IndianFinance
  # Lightweight sinking funds / envelope tracker for annual Indian expenses
  # (car insurance, Diwali, travel, home maintenance) stored in Setting JSON.
  class SinkingFunds
    STARTER_FUNDS = [
      { "name" => "Vehicle Insurance & Service", "target_amount" => 18000.0, "saved_amount" => 0.0 },
      { "name" => "Festivals & Gifts", "target_amount" => 15000.0, "saved_amount" => 0.0 },
      { "name" => "Travel & Vacation", "target_amount" => 40000.0, "saved_amount" => 0.0 }
    ].freeze

    def self.all(as_of: Date.current)
      raw = Setting.indian_sinking_funds_json.presence
      items = if raw.blank?
                seeded = STARTER_FUNDS.map do |f|
                  f.merge(
                    "id" => SecureRandom.uuid,
                    "due_date" => (as_of + 180).iso8601
                  )
                end
                save_all!(seeded)
                seeded
              else
                parsed = JSON.parse(raw)
                parsed.is_a?(Array) ? parsed : []
              end

      items.map { |f| enrich(f, as_of: as_of) }
    rescue JSON::ParserError
      []
    end

    def self.save_all!(items)
      Setting.indian_sinking_funds_json = JSON.generate(items)
      items
    end

    def self.add!(name:, target_amount:, saved_amount: 0.0, due_date:)
      list = raw_list
      entry = {
        "id" => SecureRandom.uuid,
        "name" => name.to_s.strip,
        "target_amount" => target_amount.to_f.round(2),
        "saved_amount" => saved_amount.to_f.round(2),
        "due_date" => Date.parse(due_date.to_s).iso8601
      }
      list << entry
      save_all!(list)
      enrich(entry)
    end

    def self.update_saved!(id:, saved_amount:)
      list = raw_list
      item = list.find { |f| f["id"] == id.to_s }
      return nil unless item

      item["saved_amount"] = [ saved_amount.to_f, 0.0 ].max.round(2)
      save_all!(list)
      enrich(item)
    end

    def self.delete!(id)
      list = raw_list.reject { |f| f["id"] == id.to_s }
      save_all!(list)
    end

    def self.enrich(fund, as_of: Date.current)
      target = fund["target_amount"].to_f
      saved = fund["saved_amount"].to_f
      remaining = [ target - saved, 0.0 ].max
      due = Date.parse(fund["due_date"].to_s) rescue (as_of + 180)
      months_left = [ ((due - as_of).to_f / 30.0).ceil, 1 ].max
      monthly_needed = remaining.positive? ? (remaining / months_left).round(2) : 0.0
      pct = target.positive? ? [ ((saved / target) * 100.0).round(1), 100.0 ].min : 0.0

      fund.merge(
        "remaining_amount" => remaining.round(2),
        "months_left" => months_left,
        "monthly_needed" => monthly_needed,
        "progress_percent" => pct
      )
    end

    def self.raw_list
      raw = Setting.indian_sinking_funds_json.presence
      return [] if raw.blank?

      parsed = JSON.parse(raw)
      parsed.is_a?(Array) ? parsed : []
    rescue JSON::ParserError
      []
    end
  end
end
