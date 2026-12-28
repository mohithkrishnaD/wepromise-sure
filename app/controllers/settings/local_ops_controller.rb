# frozen_string_literal: true

module Settings
  class LocalOpsController < ApplicationController
    layout "settings"

    def show
      load_state
    end

    def export_backup
      payload = LocalOps::BackupArchive.build_payload(Current.family)
      encrypted = LocalOps::BackupArchive.encrypt(payload, passphrase: params[:passphrase])
      Setting.last_local_backup_at = Time.now.utc.iso8601
      filename = "sure-backup-#{Date.today.iso8601}.surebackup.json"
      send_data encrypted, filename: filename, type: "application/json", disposition: "attachment"
    rescue ArgumentError => e
      redirect_to settings_local_ops_path, alert: e.message
    end

    def verify_backup
      load_state
      file = params[:backup_file]
      unless file
        flash.now[:alert] = "Select a .surebackup.json file to test-restore."
        return render :show, status: :unprocessable_entity
      end

      payload = LocalOps::BackupArchive.decrypt_and_verify(File.read(file.path), passphrase: params[:verify_passphrase])
      @verify_result = {
        ok: true,
        exported_at: payload["exported_at"],
        accounts_count: Array(payload["accounts"]).size,
        schema_version: payload["schema_version"]
      }
      flash.now[:notice] = "Backup verified cleanly (dry-run decrypt passed)."
      render :show
    rescue ArgumentError, JSON::ParserError => e
      @verify_result = { ok: false, error: e.message }
      flash.now[:alert] = "Backup check failed: #{e.message}"
      render :show, status: :unprocessable_entity
    end

    def export_hledger
      entries = Current.family.entries.where(entryable_type: "Transaction").order(date: :desc).limit(5000).includes(:account)
      journal = LocalOps::LedgerExport.to_hledger(entries)
      send_data journal, filename: "sure-ledger-#{Date.today.iso8601}.journal", type: "text/plain", disposition: "attachment"
    end

    def update_tax
      amounts = params.permit("80C", "80D", "80CCD1B", "HRA").to_h
      IndianFinance::TaxAndWellness.update_tax!(amounts)
      redirect_to settings_local_ops_path, notice: "Tax deduction totals saved."
    end

    def add_warranty
      IndianFinance::TaxAndWellness.add_warranty!(
        item: params[:item],
        category: params[:category],
        expiry_date: params[:expiry_date],
        notes: params[:notes]
      )
      redirect_to settings_local_ops_path, notice: "Warranty / renewal reminder saved."
    rescue Date::Error => e
      redirect_to settings_local_ops_path, alert: "Invalid expiry date: #{e.message}"
    end

    def delete_warranty
      IndianFinance::TaxAndWellness.delete_warranty!(params[:id])
      redirect_to settings_local_ops_path, notice: "Warranty entry removed."
    end

    private

      def load_state
        @indian_numbering = Setting.indian_numbering_enabled != false
        @audit = LocalOps::AirGapAudit.status
        @tax_summary = IndianFinance::TaxAndWellness.tax_summary
        @warranties = IndianFinance::TaxAndWellness.warranties

        liquid_cash = Current.family.accounts.where(accountable_type: "Depository").sum(:balance).to_f
        recent_outflows = Current.family.entries
          .where(entryable_type: "Transaction")
          .where(date: 90.days.ago.to_date..Date.today)
          .where("amount < 0")
          .sum(:amount).to_f.abs
        avg_monthly = (recent_outflows / 3.0).round(2)
        @emergency_fund = IndianFinance::TaxAndWellness.emergency_fund_status(
          liquid_cash: liquid_cash,
          monthly_expenses: avg_monthly
        )

        tx_rows = Current.family.entries
          .where(entryable_type: "Transaction")
          .where(date: 60.days.ago.to_date..Date.today)
          .order(date: :desc)
          .limit(500)
        @scan = IndianFinance::FeeAndDuplicateScanner.scan_transactions(tx_rows)

        card_snaps = Current.family.accounts.where(accountable_type: "CreditCard").filter_map do |acc|
          IndianFinance::CreditCardTools.card_snapshot(acc)
        end
        @utilization_alerts = IndianFinance::FeeAndDuplicateScanner.card_utilization_alerts(card_snaps)

        @salary_split = if params[:salary_amount].to_f.positive?
                          IndianFinance::TaxAndWellness.salary_split(income: params[:salary_amount].to_f)
                        end
      end
  end
end
