# frozen_string_literal: true

class Api::V1::TransfersController < Api::V1::BaseController
  include Pagy::Backend
  include Api::V1::TransferDecisionScoping

  before_action :ensure_read_scope, only: [ :index, :show ]
  before_action :ensure_write_scope, only: [ :create ]
  before_action :set_transfer, only: :show
  before_action :set_search, only: :index

  def index
    @per_page = safe_per_page_param
    @pagy, @transfers = pagy(
      @search.transfers_scope.order(created_at: :desc),
      page: safe_page_param,
      limit: @per_page
    )

    render :index
  end

  def show
    render :show
  end

  def create
    tp = params.require(:transfer).permit(:from_account_id, :to_account_id, :amount, :date, :exchange_rate, :idempotency_key)
    from_id = tp[:from_account_id].to_s
    to_id = tp[:to_account_id].to_s

    unless valid_uuid?(from_id) && valid_uuid?(to_id) && from_id != to_id
      return render json: { error: "validation_failed", message: "Choose two distinct valid accounts." }, status: :unprocessable_entity
    end

    writable_scope = current_resource_owner.family.accounts.writable_by(current_resource_owner)
    source_account = writable_scope.find_by(id: from_id)
    dest_account = writable_scope.find_by(id: to_id)

    unless source_account && dest_account
      return render json: { error: "forbidden", message: "Write access is required on both accounts." }, status: :forbidden
    end

    amount = begin
      BigDecimal(tp[:amount].to_s)
    rescue ArgumentError
      nil
    end
    unless amount&.positive?
      return render json: { error: "validation_failed", message: "Amount must be greater than zero." }, status: :unprocessable_entity
    end

    date = tp[:date].present? ? Date.parse(tp[:date].to_s) : Date.current
    @transfer = Transfer::Creator.new(
      family: current_resource_owner.family,
      source_account_id: source_account.id,
      destination_account_id: dest_account.id,
      date: date,
      amount: amount,
      exchange_rate: tp[:exchange_rate].presence&.to_d,
      idempotency_key: tp[:idempotency_key].presence
    ).create

    if @transfer.persisted?
      render :show, status: :created
    else
      render json: { error: "validation_failed", message: "Transfer could not be created.", errors: @transfer.errors.full_messages }, status: :unprocessable_entity
    end
  rescue Date::Error
    render json: { error: "validation_failed", message: "Invalid transfer date." }, status: :unprocessable_entity
  end

  private

    def set_transfer
      raise ActiveRecord::RecordNotFound unless valid_uuid?(params[:id])

      @transfer = transfers_scope.find(params[:id])
    end

    def set_search
      @search = transfer_decision_search(transfers_scope, status: enum_filter_param(:status, Transfer.statuses.keys))
    end

    def transfers_scope
      transfer_decision_scope(Transfer)
    end
end
