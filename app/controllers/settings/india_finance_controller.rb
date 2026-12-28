# frozen_string_literal: true

module Settings
  class IndiaFinanceController < ApplicationController
    layout "settings"

    def show
      load_dashboard_state
    end

    def seed_rules
      result = IndianFinance::MerchantRulesPack.seed_for!(Current.family)
      redirect_to settings_india_finance_path,
                  notice: "Indian UPI rules ready: #{result[:created]} added, #{result[:skipped]} already existed."
    end

    def create_fund
      IndianFinance::SinkingFunds.add!(
        name: params[:name],
        target_amount: params[:target_amount],
        saved_amount: params[:saved_amount].presence || 0,
        due_date: params[:due_date].presence || (Date.current + 180)
      )
      redirect_to settings_india_finance_path, notice: "Sinking fund added."
    rescue ArgumentError, Date::Error => e
      redirect_to settings_india_finance_path, alert: "Could not add sinking fund: #{e.message}"
    end

    def update_fund
      if IndianFinance::SinkingFunds.update_saved!(id: params[:id], saved_amount: params[:saved_amount])
        redirect_to settings_india_finance_path, notice: "Sinking fund updated."
      else
        redirect_to settings_india_finance_path, alert: "Sinking fund not found."
      end
    end

    def delete_fund
      IndianFinance::SinkingFunds.delete!(params[:id])
      redirect_to settings_india_finance_path, notice: "Sinking fund removed."
    end

    def toggle_numbering
      Setting.indian_numbering_enabled = params[:indian_numbering_enabled] == "1"
      redirect_to settings_india_finance_path, notice: "Numbering preference saved."
    end

    private

      def load_dashboard_state
        @indian_numbering = Setting.indian_numbering_enabled != false
        @safe_to_spend = IndianFinance::SafeToSpend.for_family(Current.family)
        @cards = Current.family.accounts.where(accountable_type: "CreditCard").filter_map do |acc|
          IndianFinance::CreditCardTools.card_snapshot(acc)
        end
        @sinking_funds = IndianFinance::SinkingFunds.all
        @fy_current = Period.from_key("current_fy")
        @fy_last = Period.from_key("last_fy")

        if params[:emi_principal].to_f.positive? && params[:emi_months].to_i.positive?
          @emi_schedule = IndianFinance::CreditCardTools.emi_schedule(
            principal: params[:emi_principal].to_f,
            annual_rate_percent: params[:emi_rate].to_f,
            tenure_months: params[:emi_months].to_i,
            processing_fee: params[:emi_fee].to_f
          )
        end
      end
  end
end
