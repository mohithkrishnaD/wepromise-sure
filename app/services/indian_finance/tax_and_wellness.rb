# frozen_string_literal: true

require "json"
require "securerandom"

module IndianFinance
  # INDmoney / Kuvera / Jupiter inspired local tools:
  # 1. Indian tax deduction tracker (80C / 80D / NPS 80CCD(1B) / HRA)
  # 2. Emergency fund meter (months of expenses covered)
  # 3. Salary day auto-split planner
  # 4. Warranty & policy renewal vault (30-day expiry alerts)
  class TaxAndWellness
    TAX_LIMITS = {
      "80C" => { label: "Section 80C (PPF, ELSS, EPF, LIC, Tuition)", limit: 150_000.0 },
      "80D" => { label: "Section 80D (Health Insurance)", limit: 50_000.0 },
      "80CCD1B" => { label: "Section 80CCD(1B) (NPS Extra)", limit: 50_000.0 },
      "HRA" => { label: "HRA / Home Rent Claimed", limit: nil }
    }.freeze

    def self.tax_summary
      stored = JSON.parse(Setting.indian_tax_deductions_json.presence || "{}") rescue {}
      TAX_LIMITS.map do |section, meta|
        used = stored[section].to_f.round(2)
        limit = meta[:limit]
        remaining = limit ? [ limit - used, 0.0 ].max.round(2) : nil
        pct = limit&.positive? ? [ ((used / limit) * 100.0).round(1), 100.0 ].min : nil
        { section: section, label: meta[:label], used: used, limit: limit, remaining: remaining, progress_percent: pct }
      end
    end

    def self.update_tax!(section_amounts)
      current = JSON.parse(Setting.indian_tax_deductions_json.presence || "{}") rescue {}
      TAX_LIMITS.each_key do |sec|
        current[sec] = [ section_amounts[sec].to_f, 0.0 ].max.round(2) if section_amounts.key?(sec)
      end
      Setting.indian_tax_deductions_json = JSON.generate(current)
      tax_summary
    end

    def self.emergency_fund_status(liquid_cash:, monthly_expenses:, target_months: 6.0)
      cash = liquid_cash.to_f
      burn = monthly_expenses.to_f
      months = burn.positive? ? (cash / burn).round(1) : 0.0
      target_amount = (burn * target_months).round(2)
      pct = target_amount.positive? ? [ ((cash / target_amount) * 100.0).round(1), 100.0 ].min : 0.0
      {
        liquid_cash: cash.round(2),
        monthly_expenses: burn.round(2),
        months_covered: months,
        target_months: target_months,
        target_amount: target_amount,
        progress_percent: pct,
        shortfall: [ target_amount - cash, 0.0 ].max.round(2)
      }
    end

    def self.salary_split(income:, needs_pct: 50, wants_pct: 20, sips_pct: 20, emergency_pct: 10)
      inc = income.to_f
      [
        { bucket: "Needs (Rent, Bills, Groceries)", pct: needs_pct, amount: (inc * needs_pct / 100.0).round(2) },
        { bucket: "Wants (Dining, Fun, Shopping)", pct: wants_pct, amount: (inc * wants_pct / 100.0).round(2) },
        { bucket: "SIPs & Investments", pct: sips_pct, amount: (inc * sips_pct / 100.0).round(2) },
        { bucket: "Emergency & Sinking Funds", pct: emergency_pct, amount: (inc * emergency_pct / 100.0).round(2) }
      ]
    end

    def self.warranties(as_of: Date.today)
      raw = JSON.parse(Setting.indian_warranties_json.presence || "[]") rescue []
      Array(raw).map do |w|
        exp = Date.parse(w["expiry_date"].to_s) rescue nil
        days_left = exp ? (exp - as_of).to_i : nil
        w.merge("days_left" => days_left, "expiring_soon" => days_left && days_left <= 30)
      end.sort_by { |w| w["days_left"] || 9999 }
    end

    def self.add_warranty!(item:, category:, expiry_date:, notes: nil)
      list = JSON.parse(Setting.indian_warranties_json.presence || "[]") rescue []
      entry = {
        "id" => SecureRandom.uuid,
        "item" => item.to_s.strip,
        "category" => category.to_s.strip,
        "expiry_date" => Date.parse(expiry_date.to_s).iso8601,
        "notes" => notes.to_s.strip
      }
      list << entry
      Setting.indian_warranties_json = JSON.generate(list)
      entry
    end

    def self.delete_warranty!(id)
      list = JSON.parse(Setting.indian_warranties_json.presence || "[]") rescue []
      list.reject! { |w| w["id"] == id.to_s }
      Setting.indian_warranties_json = JSON.generate(list)
    end
  end
end
