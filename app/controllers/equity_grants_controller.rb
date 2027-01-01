# Grants on a stock plan account.
class EquityGrantsController < ApplicationController
  include AiFeatureGuard, DefersExchangeRates, StreamExtensions

  TAB = "grants".freeze

  defer_exchange_rates only: :index

  before_action :set_account, only: %i[index new create documents upload read_statements]
  before_action :set_grant, only: %i[edit update destroy forfeit]
  before_action -> { require_account_permission!(@account) }, except: :index
  requires_ai :extract_pdf, only: %i[documents upload read_statements]

  def index
    @summary = EquityGrant::Summary.new(@account)
    @can_edit = AccountPolicy.new(Current.user, @account).permits?(:write)
  end

  def new
    @grant = @account.equity_grants.new
  end

  def create
    @grant = @account.equity_grants.new(grant_params)

    if @grant.save
      frame_redirect_to grants_tab_path, notice: t(".created")
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @grant.update(changed_grant_params)
      frame_redirect_to grants_tab_path, notice: t(".updated")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @grant.destroy!
    redirect_to grants_tab_path, notice: t(".deleted")
  end

  # Ends the grant today, e.g. after leaving the company. Editing the grant can
  # change the date or clear it.
  def forfeit
    @grant.forfeit!
    redirect_to grants_tab_path, notice: t(".forfeited")
  end

  def documents
  end

  # Stores each PDF as an account statement (it shows on the Statements tab
  # too) and queues it to be read.
  def upload
    files = Array(params[:files]).select { |file| file.respond_to?(:read) }
    return frame_redirect_to grants_tab_path, alert: t(".no_files") if files.empty?

    queued = 0
    rejected = []
    elsewhere = []
    files.each do |file|
      prepared = AccountStatement.prepare_upload!(file)
      statement = AccountStatement.create_from_prepared_upload!(family: Current.family, account: @account, prepared_upload: prepared)
      queued += queue_read(statement)
    rescue AccountStatement::DuplicateUploadError => e
      if e.statement.account_id == @account.id
        queued += queue_read(e.statement)
      else
        elsewhere << file.original_filename.to_s
      end
    rescue AccountStatement::InvalidUploadError, ActiveRecord::RecordInvalid
      rejected << file.original_filename.to_s
    end

    notice = t(".queued", count: queued)
    notice += " " + t(".rejected", files: rejected.join(", ")) if rejected.any?
    notice += " " + t(".elsewhere", files: elsewhere.join(", ")) if elsewhere.any?
    frame_redirect_to grants_tab_path, notice: notice
  end

  # Reads the account's PDF statements that haven't been read for grants yet.
  def read_statements
    statements = @account.account_statements.where(content_type: "application/pdf", equity_grants_read_at: nil)
    queued = statements.sum { |statement| queue_read(statement) }
    frame_redirect_to grants_tab_path, notice: t("equity_grants.upload.queued", count: queued)
  end

  private
    def set_account
      @account = accessible_accounts.find(params[:account_id])
    end

    def set_grant
      @grant = EquityGrant.where(account: accessible_accounts).find(params[:id])
      @account = @grant.account
    end

    def grants_tab_path
      account_path(@account, tab: TAB)
    end

    def queue_read(statement)
      return 0 unless statement.content_type == "application/pdf"

      EquityGrantDocumentReadJob.perform_later(statement, Current.user)
      1
    end

    def grant_params
      params.require(:equity_grant).permit(:grant_identifier, :ticker, :grant_type, :grant_date, :total_units, :strike_price, :forfeited_on, :notes)
    end

    # Only the fields the form changed, so one opened before someone corrected
    # the grant doesn't undo that. The form sends what each held as "<field>_was".
    def changed_grant_params
      grant_params.reject do |name, value|
        was = params[:equity_grant]["#{name}_was"]
        type = EquityGrant.type_for_attribute(name)
        was && type.cast(value) == type.cast(was)
      end
    end
end
