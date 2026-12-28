# frozen_string_literal: true

module Settings
  class IndiaWealthController < ApplicationController
    layout "settings"

    def show
      load_state
    end

    def parse_cas
      load_state
      file = params[:cas_file]
      unless file
        flash.now[:alert] = "Please select a CAMS or KFintech CAS PDF file."
        return render :show, status: :unprocessable_entity
      end

      raw_text = extract_pdf_text(file.path, password: params[:cas_password].to_s)
      @cas_folios = IndianWealth::CasParser.parse_text(raw_text)
      flash.now[:notice] = "Parsed #{@cas_folios.size} mutual fund folio(s) locally."
      render :show
    rescue StandardError => e
      flash.now[:alert] = "Could not parse CAS PDF: #{e.message}"
      render :show, status: :unprocessable_entity
    end

    def parse_broker
      load_state
      file = params[:broker_file]
      unless file
        flash.now[:alert] = "Please select a Zerodha / Groww / Upstox CSV or Excel file."
        return render :show, status: :unprocessable_entity
      end

      csv_text = if file.original_filename.to_s.downcase.end_with?(".xlsx", ".xls")
                   Import::SpreadsheetConverter.to_csv(file.path)
                 else
                   File.read(file.path, encoding: "bom|utf-8")
                 end
      @broker_summary = IndianWealth::BrokerImporter.summarize_trades_csv(csv_text)
      flash.now[:notice] = "Analyzed #{@broker_summary[:trades].size} trade(s) into STCG / LTCG buckets."
      render :show
    rescue StandardError => e
      flash.now[:alert] = "Could not parse broker report: #{e.message}"
      render :show, status: :unprocessable_entity
    end

    def create_asset
      IndianWealth::FixedIncomeTracker.add!(
        name: params[:name],
        asset_type: params[:asset_type],
        principal: params[:principal],
        annual_rate_percent: params[:annual_rate_percent],
        start_date: params[:start_date],
        maturity_date: params[:maturity_date],
        quantity_grams: params[:quantity_grams],
        rate_per_gram: params[:rate_per_gram]
      )
      redirect_to settings_india_wealth_path, notice: "Asset added to local tracker."
    rescue ArgumentError, Date::Error => e
      redirect_to settings_india_wealth_path, alert: "Could not add asset: #{e.message}"
    end

    def delete_asset
      IndianWealth::FixedIncomeTracker.delete!(params[:id])
      redirect_to settings_india_wealth_path, notice: "Asset removed."
    end

    def create_split
      IndianWealth::FriendSplits.add!(
        description: params[:description],
        friend_name: params[:friend_name],
        total_amount: params[:total_amount],
        friend_share: params[:friend_share],
        direction: params[:direction],
        friend_upi: params[:friend_upi],
        date: params[:date].presence || Date.today
      )
      redirect_to settings_india_wealth_path, notice: "Friend split recorded."
    rescue ArgumentError, Date::Error => e
      redirect_to settings_india_wealth_path, alert: "Could not add split: #{e.message}"
    end

    def settle_split
      IndianWealth::FriendSplits.settle!(params[:id])
      redirect_to settings_india_wealth_path, notice: "Marked split as settled."
    end

    def delete_split
      IndianWealth::FriendSplits.delete!(params[:id])
      redirect_to settings_india_wealth_path, notice: "Split removed."
    end

    private

      def load_state
        @indian_numbering = Setting.indian_numbering_enabled != false
        @assets = IndianWealth::FixedIncomeTracker.all
        @splits = IndianWealth::FriendSplits.all
        @net_balances = IndianWealth::FriendSplits.net_balances(@splits)
      end

      def extract_pdf_text(path, password:)
        target = if password.present? && defined?(PdfDecryptor)
                   PdfDecryptor.decrypt_to_tempfile(path, password: password)&.path || path
                 else
                   path
                 end
        stdout, _stderr, _status = Open3.capture3("pdftotext", "-layout", target, "-")
        stdout
      end
  end
end
