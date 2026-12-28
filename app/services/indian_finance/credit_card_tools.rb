# frozen_string_literal: true

module IndianFinance
  # Credit card billing cycle snapshot, No-Cost / Card EMI installment scheduler,
  # and customizable reward/cashback estimator built on top of Sure's CreditCard model.
  class CreditCardTools
    EmiInstallment = Data.define(:number, :due_date, :principal, :interest, :gst, :total)
    EmiSchedule = Data.define(
      :principal, :tenure_months, :annual_rate_percent, :processing_fee,
      :monthly_emi, :total_interest, :total_gst, :total_payable, :installments
    )

    DEFAULT_CASHBACK_RATES = {
      "swiggy" => 5.0,
      "zomato" => 5.0,
      "amazon" => 5.0,
      "flipkart" => 5.0,
      "myntra" => 5.0,
      "default" => 1.0
    }.freeze

    def self.emi_schedule(principal:, annual_rate_percent: 0.0, tenure_months:, processing_fee: 0.0, gst_rate: 18.0, start_date: Date.current)
      p = principal.to_f
      n = tenure_months.to_i
      raise ArgumentError, "principal must be positive" unless p.positive?
      raise ArgumentError, "tenure_months must be positive" unless n.positive?

      monthly_rate = (annual_rate_percent.to_f / 12.0) / 100.0
      fee = processing_fee.to_f
      gst_pct = gst_rate.to_f / 100.0

      base_emi = if monthly_rate.zero?
                   p / n
                 else
                   factor = (1 + monthly_rate)**n
                   p * monthly_rate * factor / (factor - 1)
                 end

      remaining = p
      total_interest = 0.0
      total_gst = (fee * gst_pct).round(2)
      installments = []

      (1..n).each do |i|
        interest = (remaining * monthly_rate).round(2)
        interest_gst = (interest * gst_pct).round(2)
        principal_part = if i == n
                           remaining.round(2)
                         else
                           (base_emi - interest).round(2)
                         end
        remaining = [ remaining - principal_part, 0.0 ].max
        total_interest += interest
        total_gst += interest_gst
        due = start_date.next_month(i)
        installments << EmiInstallment.new(
          number: i,
          due_date: due,
          principal: principal_part,
          interest: interest,
          gst: interest_gst,
          total: (principal_part + interest + interest_gst).round(2)
        )
      end

      total_payable = (p + total_interest + fee + total_gst).round(2)
      EmiSchedule.new(
        principal: p.round(2),
        tenure_months: n,
        annual_rate_percent: annual_rate_percent.to_f,
        processing_fee: fee.round(2),
        monthly_emi: base_emi.round(2),
        total_interest: total_interest.round(2),
        total_gst: total_gst.round(2),
        total_payable: total_payable,
        installments: installments
      )
    end

    def self.estimate_cashback(transactions:, custom_rates: {})
      rates = DEFAULT_CASHBACK_RATES.merge(
        (custom_rates || {}).transform_keys { |k| k.to_s.downcase }
      )
      default_rate = rates.fetch("default", 1.0).to_f
      total_spend = 0.0
      total_cashback = 0.0

      Array(transactions).each do |tx|
        name = (tx.respond_to?(:name) ? tx.name : tx[:name] || tx["name"]).to_s.downcase
        raw_amount = tx.respond_to?(:amount) ? tx.amount : (tx[:amount] || tx["amount"])
        amount = raw_amount.to_f.abs
        next if amount.zero?

        matched_rate = rates.find { |kw, _| kw != "default" && name.include?(kw) }&.last&.to_f
        rate = matched_rate || default_rate
        total_spend += amount
        total_cashback += amount * (rate / 100.0)
      end

      {
        total_spend: total_spend.round(2),
        estimated_cashback: total_cashback.round(2),
        effective_rate: total_spend.positive? ? ((total_cashback / total_spend) * 100.0).round(2) : 0.0
      }
    end

    def self.card_snapshot(account, as_of: Date.current)
      cc = account.accountable
      return nil unless cc.is_a?(CreditCard)

      balance = account.balance.to_f.abs
      limit = account.respond_to?(:balance) && cc.respond_to?(:credit_limit) ? cc.credit_limit.to_f : 0.0
      last_close = cc.last_statement_close_date(as_of: as_of)
      next_due = cc.next_payment_due_date(as_of: as_of)
      days_due = cc.days_until_due(as_of: as_of)
      statement_bal = cc.last_statement_balance_money(as_of: as_of)&.amount&.to_f
      unbilled = statement_bal ? [ balance - statement_bal, 0.0 ].max : balance
      min_due = cc.minimum_payment.present? ? cc.minimum_payment.to_f : (statement_bal.to_f * 0.05).round(2)
      utilization = limit.positive? ? ((balance / limit) * 100.0).round(1) : nil

      {
        account_id: account.id,
        name: account.name,
        balance: balance.round(2),
        statement_balance: statement_bal&.round(2),
        unbilled_spend: unbilled.round(2),
        minimum_due: min_due.round(2),
        credit_limit: limit.positive? ? limit.round(2) : nil,
        utilization_percent: utilization,
        last_statement_close_date: last_close,
        next_due_date: next_due,
        days_until_due: days_due
      }
    end
  end
end
