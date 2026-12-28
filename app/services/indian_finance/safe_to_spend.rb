# frozen_string_literal: true

module IndianFinance
  # Computes Liquid Cash − Upcoming 30-Day Bills / Credit Card Dues = Safe to Spend.
  class SafeToSpend
    def self.for_family(family, as_of: Date.current, horizon_days: 30)
      return empty_result(as_of, horizon_days) unless family

      liquid_accounts = family.accounts.where(accountable_type: "Depository")
      liquid_balance = liquid_accounts.sum(:balance).to_f.round(2)

      horizon_end = as_of + horizon_days
      bills = []

      # 1. Credit card statement dues within the horizon
      family.accounts.where(accountable_type: "CreditCard").find_each do |acc|
        snap = CreditCardTools.card_snapshot(acc, as_of: as_of)
        next unless snap && snap[:next_due_date]
        next if snap[:next_due_date] > horizon_end

        due_amt = (snap[:statement_balance] || snap[:balance]).to_f
        next unless due_amt.positive?

        bills << {
          label: "#{acc.name} (Card Due)",
          amount: due_amt.round(2),
          due_date: snap[:next_due_date],
          source: "credit_card"
        }
      end

      # 2. Scheduled / recurring outflows if the model exists in this schema
      if defined?(RecurringTransaction)
        RecurringTransaction.where(family_id: family.id, active: true).find_each do |rt|
          next_date = rt.respond_to?(:next_due_date) ? rt.next_due_date : nil
          next unless next_date && next_date >= as_of && next_date <= horizon_end

          amt = rt.respond_to?(:amount) ? rt.amount.to_f.abs : 0.0
          next unless amt.positive?

          bills << {
            label: rt.respond_to?(:name) ? rt.name : "Recurring Bill",
            amount: amt.round(2),
            due_date: next_date,
            source: "recurring"
          }
        end
      end

      bills.sort_by! { |b| b[:due_date] }
      upcoming_total = bills.sum { |b| b[:amount] }.round(2)

      {
        as_of: as_of,
        horizon_days: horizon_days,
        liquid_balance: liquid_balance,
        upcoming_bills_total: upcoming_total,
        safe_to_spend: (liquid_balance - upcoming_total).round(2),
        bills: bills
      }
    end

    def self.empty_result(as_of, horizon_days)
      {
        as_of: as_of,
        horizon_days: horizon_days,
        liquid_balance: 0.0,
        upcoming_bills_total: 0.0,
        safe_to_spend: 0.0,
        bills: []
      }
    end
  end
end
