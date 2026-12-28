# frozen_string_literal: true

require "json"
require "securerandom"

module IndianWealth
  # Local tracker for Indian fixed-income and gold assets (FD, RD, PPF, EPF,
  # NPS, SGB, Physical Gold) with compound interest / valuation helpers.
  class FixedIncomeTracker
    ASSET_TYPES = %w[FD RD PPF EPF NPS SGB Gold].freeze

    def self.all(as_of: Date.today)
      raw_list.map { |item| enrich(item, as_of: as_of) }
    end

    def self.add!(name:, asset_type:, principal:, annual_rate_percent:, start_date:, maturity_date: nil, quantity_grams: nil, rate_per_gram: nil)
      type = ASSET_TYPES.include?(asset_type.to_s) ? asset_type.to_s : "FD"
      list = raw_list
      entry = {
        "id" => SecureRandom.uuid,
        "name" => name.to_s.strip,
        "asset_type" => type,
        "principal" => principal.to_f.round(2),
        "annual_rate_percent" => annual_rate_percent.to_f.round(2),
        "start_date" => Date.parse(start_date.to_s).iso8601,
        "maturity_date" => maturity_date.present? ? Date.parse(maturity_date.to_s).iso8601 : nil,
        "quantity_grams" => quantity_grams.present? ? quantity_grams.to_f : nil,
        "rate_per_gram" => rate_per_gram.present? ? rate_per_gram.to_f : nil
      }
      list << entry
      save_all!(list)
      enrich(entry)
    end

    def self.delete!(id)
      save_all!(raw_list.reject { |i| i["id"] == id.to_s })
    end

    def self.save_all!(list)
      Setting.indian_fixed_income_json = JSON.generate(list)
      list
    end

    def self.enrich(item, as_of: Date.today)
      principal = item["principal"].to_f
      rate = item["annual_rate_percent"].to_f / 100.0
      start_dt = Date.parse(item["start_date"].to_s) rescue as_of
      mat_dt = item["maturity_date"].present? ? (Date.parse(item["maturity_date"].to_s) rescue nil) : nil

      current_value = if %w[Gold SGB].include?(item["asset_type"]) && item["quantity_grams"].to_f.positive? && item["rate_per_gram"].to_f.positive?
                        (item["quantity_grams"].to_f * item["rate_per_gram"].to_f).round(2)
                      else
                        elapsed_years = [ (as_of - start_dt).to_f / 365.0, 0.0 ].max
                        compound_value(principal: principal, annual_rate: rate, years: elapsed_years, asset_type: item["asset_type"])
                      end

      maturity_value = if mat_dt && mat_dt > start_dt
                         total_years = (mat_dt - start_dt).to_f / 365.0
                         compound_value(principal: principal, annual_rate: rate, years: total_years, asset_type: item["asset_type"])
                       else
                         current_value
                       end

      item.merge(
        "current_value" => current_value,
        "maturity_value" => maturity_value,
        "gain" => (current_value - principal).round(2)
      )
    end

    def self.compound_value(principal:, annual_rate:, years:, asset_type:)
      return principal.round(2) if annual_rate <= 0 || years <= 0

      freq = asset_type == "FD" ? 4.0 : 1.0 # Indian bank FDs typically compound quarterly
      (principal * ((1.0 + (annual_rate / freq))**(freq * years))).round(2)
    end

    def self.raw_list
      raw = Setting.indian_fixed_income_json.presence
      return [] if raw.blank?

      parsed = JSON.parse(raw)
      parsed.is_a?(Array) ? parsed : []
    rescue JSON::ParserError
      []
    end
  end
end
