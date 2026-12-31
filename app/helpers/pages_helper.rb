module PagesHelper
  def dashboard_investment_summary_cache_key(family:, period:)
    [
      "dashboard_investment_summary_v2",
      family.build_cache_key("dash_inv_summary", invalidate_on_data_updates: true),
      Current.user&.id,
      Current.account_share_version,
      I18n.locale,
      family.date_format,
      period.key,
      period.start_date,
      period.end_date,
      family.entries_cache_version,
      family.holdings_version,
      ExchangeRate::CONVERSION_CACHE_VERSION,
      ExchangeRate.updated_at_version,
      dashboard_family_transfers_version(family),
      dashboard_family_securities_version(family)
    ]
  end

  def dashboard_net_worth_chart_cache_key(family:, balance_sheet:, period:)
    [
      "dashboard_net_worth_chart_v2",
      family.build_cache_key("dash_nw_chart", invalidate_on_data_updates: true),
      Current.user&.id,
      Current.account_share_version,
      balance_sheet.syncing?,
      I18n.locale,
      family.date_format,
      Date.current,
      period.key,
      period.start_date,
      period.end_date,
      ExchangeRate::CONVERSION_CACHE_VERSION,
      ExchangeRate.updated_at_version
    ]
  end

  def dashboard_balance_sheet_cache_key(family:, balance_sheet:)
    acc_count, acc_max_at = Current.user.accessible_accounts.visible.pick(Arel.sql("count(*)"), Arel.sql("max(accounts.updated_at)"))
    [
      "dashboard_balance_sheet_v1",
      ENV["BUILD_COMMIT_SHA"].presence || (@app_version ||= Sure.version.to_s),
      family.build_cache_key("dash_balance_sheet", invalidate_on_data_updates: true),
      Current.user&.id,
      Current.account_share_version,
      Current.user&.always_expanded_account_groups&.sort,
      balance_sheet.syncing?,
      I18n.locale,
      family.currency,
      family.date_format,
      ExchangeRate::CONVERSION_CACHE_VERSION,
      ExchangeRate.updated_at_version,
      "#{acc_count}-#{acc_max_at&.to_f}"
    ]
  end

  private
    def dashboard_family_transfers_version(family)
      leg_ids = family.entries.where(entryable_type: "Transaction").select(:entryable_id)
      count, max_at = Transfer
        .where(inflow_transaction_id: leg_ids)
        .or(Transfer.where(outflow_transaction_id: leg_ids))
        .pick(Arel.sql("count(*)"), Arel.sql("max(transfers.updated_at)"))
      "#{count}-#{max_at&.to_f}"
    end

    def dashboard_family_securities_version(family)
      count, max_at = Security
        .where(id: Holding.where(account_id: family.accounts.select(:id)).select(:security_id))
        .pick(Arel.sql("count(*)"), Arel.sql("max(securities.updated_at)"))
      "#{count}-#{max_at&.to_f}"
    end
end
