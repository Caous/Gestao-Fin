# frozen_string_literal: true

class Api::V1::AccountsController < Api::V1::BaseController
  include Pagy::Backend

  # Ensure proper scope authorization for read access
  before_action :ensure_read_scope, only: [ :index, :show ]
  before_action :ensure_write_scope, only: [ :create, :update, :destroy ]
  before_action :set_account, only: [ :update, :destroy ]

  # Raised for a request body the account cannot be built or changed from.
  class InvalidAccountParams < StandardError; end

  def index
    @per_page = safe_per_page_param

    @pagy, @accounts = pagy(
      accounts_scope.alphabetically,
      page: safe_page_param,
      limit: @per_page
    )

    render :index
  rescue => e
    Rails.logger.error "AccountsController#index error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error
  end

  def show
    unless valid_uuid?(params[:id])
      render json: {
        error: "not_found",
        message: "Account not found"
      }, status: :not_found
      return
    end

    @account = accounts_scope.find(params[:id])

    render :show
  rescue ActiveRecord::RecordNotFound
    render json: {
      error: "not_found",
      message: "Account not found"
    }, status: :not_found
  rescue => e
    Rails.logger.error "AccountsController#show error: #{e.message}"
    Rails.logger.error e.backtrace.join("\n")

    render json: {
      error: "internal_server_error",
      message: "An unexpected error occurred"
    }, status: :internal_server_error
  end

  def create
    return render_forbidden("You cannot create accounts") unless AccountPolicy.new(current_resource_owner, Account).create?

    family = current_resource_owner.family
    accountable_class = accountable_class_param
    attributes = writable_attributes(accountable_class).merge(
      accountable_type: accountable_class.name,
      currency: account_params[:currency].presence || family.currency,
      owner: current_resource_owner
    )
    attributes[:balance] = balance_param(attributes[:currency]) || 0

    Account.transaction do
      @account = family.accounts.create_and_sync(attributes, opening_balance_date: opening_balance_date_param)
      @account.lock_saved_attributes!
    end

    render :show, status: :created
  rescue InvalidAccountParams => e
    render_account_error("Account could not be created", [ e.message ])
  rescue ActiveRecord::RecordInvalid => e
    render_account_error("Account could not be created", e.record.errors.full_messages.presence || [ e.message ])
  rescue => e
    render_internal_error("create", e)
  end

  def update
    return render_forbidden("You cannot change this account") unless AccountPolicy.new(current_resource_owner, @account).update?

    attributes = writable_attributes(@account.accountable_class)
    new_balance = balance_param(@account.currency)
    error_messages = nil

    saved = Account.transaction do
      # The balance and the other fields are one request: both apply or neither.
      if new_balance && new_balance != @account.balance
        result = @account.set_current_balance(new_balance)
        unless result.success?
          error_messages = [ result.error.to_s ]
          raise ActiveRecord::Rollback
        end
      end

      @account.assign_attributes(attributes)
      unless @account.save
        error_messages = @account.errors.full_messages
        raise ActiveRecord::Rollback
      end

      @account.lock_saved_attributes!
      true
    rescue ActiveRecord::RecordInvalid => e
      error_messages = e.record.errors.full_messages.presence || [ e.message ]
      raise ActiveRecord::Rollback
    end

    return render_account_error("Account could not be updated", error_messages) unless saved

    render :show
  rescue InvalidAccountParams => e
    render_account_error("Account could not be updated", [ e.message ])
  rescue => e
    render_internal_error("update", e)
  end

  def destroy
    return render_forbidden("Only the account owner can delete it") unless AccountPolicy.new(current_resource_owner, @account).destroy?
    return render_account_error("Account could not be deleted", [ "Linked accounts must be unlinked before deletion" ]) if @account.linked?

    if @account.destroy_later == false
      render_account_error("Account could not be deleted", [ "Deletion could not be scheduled" ])
    else
      render json: { message: "Account scheduled for deletion" }, status: :ok
    end
  rescue AASM::InvalidTransition
    render_account_error("Account could not be deleted", [ "Account is already being deleted" ])
  rescue => e
    render_internal_error("destroy", e)
  end

  private

    def ensure_read_scope
      authorize_scope!(:read)
    end

    def ensure_write_scope
      authorize_scope!(:write)
    end

    def set_account
      raise ActiveRecord::RecordNotFound unless valid_uuid?(params[:id])

      @account = current_resource_owner.family.accounts
                                       .accessible_by(current_resource_owner)
                                       .where.not(status: "pending_deletion")
                                       .find(params[:id])
    rescue ActiveRecord::RecordNotFound
      render json: { error: "not_found", message: "Account not found" }, status: :not_found
    end

    def account_params
      params.fetch(:account, {}).permit(
        :name, :balance, :balance_cents, :currency, :account_type, :subtype,
        :institution_name, :institution_domain, :notes, :exclude_from_reports,
        :opening_balance_date
      )
    end

    # Fields create and update both accept. The account type is fixed at creation.
    def writable_attributes(accountable_class)
      attributes = account_params.slice(:name, :institution_name, :institution_domain, :notes, :exclude_from_reports).to_h.symbolize_keys

      if account_params.key?(:subtype)
        subtype = account_params[:subtype].presence
        if subtype && !accountable_class::SUBTYPES.key?(subtype)
          raise InvalidAccountParams, "subtype must be one of: #{accountable_class::SUBTYPES.keys.join(', ')}"
        end
        attributes[:subtype] = subtype
      end

      attributes
    end

    def accountable_class_param
      type = account_params[:account_type].to_s
      Accountable.from_type(type.camelize) ||
        raise(InvalidAccountParams, "account_type must be one of: #{Accountable::TYPES.map(&:underscore).join(', ')}")
    end

    # The balance as a decimal, from `balance` or from `balance_cents` in the
    # currency's minor unit. Nil when the request names neither.
    def balance_param(currency)
      if account_params[:balance_cents].present?
        cents = Integer(account_params[:balance_cents].to_s, exception: false)
        raise InvalidAccountParams, "balance_cents must be an integer" if cents.nil?

        cents.to_d / Money::Currency.new(currency).minor_unit_conversion
      elsif account_params[:balance].present?
        BigDecimal(account_params[:balance].to_s, exception: false) ||
          raise(InvalidAccountParams, "balance must be a number")
      end
    rescue Money::Currency::UnknownCurrencyError
      raise InvalidAccountParams, "currency is not supported"
    end

    def opening_balance_date_param
      raw = account_params[:opening_balance_date].presence
      return Time.zone.today - 2.years unless raw

      Date.iso8601(raw.to_s)
    rescue Date::Error
      raise InvalidAccountParams, "opening_balance_date must be an ISO 8601 date"
    end

    def render_forbidden(message)
      render json: { error: "forbidden", message: message }, status: :forbidden
    end

    def render_account_error(message, errors)
      render json: { error: "validation_failed", message: message, errors: errors }, status: :unprocessable_entity
    end

    def render_internal_error(action, error)
      Rails.logger.error "AccountsController##{action} error: #{error.message}"
      Rails.logger.error error.backtrace.join("\n")

      render json: { error: "internal_server_error", message: "An unexpected error occurred" }, status: :internal_server_error
    end

    def accounts_scope
      scope = current_resource_owner.family.accounts
                                    .accessible_by(current_resource_owner)
                                    .includes(:accountable, account_providers: :provider)
      include_disabled_accounts? ? scope : scope.visible
    end

    def include_disabled_accounts?
      ActiveModel::Type::Boolean.new.cast(params[:include_disabled])
    end
end
