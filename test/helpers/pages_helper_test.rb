require "test_helper"

class PagesHelperTest < ActionView::TestCase
  include PagesHelper

  setup do
    @user = users(:family_admin)
    Current.session = @user.sessions.create!
    @family = @user.family
  end

  teardown { Current.reset }

  test "dashboard_investment_summary_cache_key changes with holdings, entries, exchange rates, and period" do
    base = dashboard_investment_summary_cache_key(family: @family, period: Period.last_30_days)

    assert_not_equal base, dashboard_investment_summary_cache_key(family: @family, period: Period.last_90_days)

    ExchangeRate.create!(from_currency: "CHF", to_currency: "USD", date: Date.current, rate: 1.1)
    after_rate = dashboard_investment_summary_cache_key(family: @family, period: Period.last_30_days)
    assert_not_equal base, after_rate

    holdings(:one).touch
    assert_not_equal after_rate, dashboard_investment_summary_cache_key(family: @family, period: Period.last_30_days)
  end

  test "dashboard_net_worth_chart_cache_key changes with syncing state, period, and exchange rates" do
    balance_sheet = @family.balance_sheet
    balance_sheet.stubs(:syncing?).returns(false)
    base = dashboard_net_worth_chart_cache_key(family: @family, balance_sheet: balance_sheet, period: Period.last_30_days)

    assert_not_equal base, dashboard_net_worth_chart_cache_key(family: @family, balance_sheet: balance_sheet, period: Period.last_90_days)

    balance_sheet.stubs(:syncing?).returns(true)
    assert_not_equal base, dashboard_net_worth_chart_cache_key(family: @family, balance_sheet: balance_sheet, period: Period.last_30_days)

    balance_sheet.stubs(:syncing?).returns(false)
    ExchangeRate.create!(from_currency: "CHF", to_currency: "USD", date: Date.current, rate: 1.1)
    assert_not_equal base, dashboard_net_worth_chart_cache_key(family: @family, balance_sheet: balance_sheet, period: Period.last_30_days)
  end

  test "dashboard_balance_sheet_cache_key changes with account updates and always-expanded groups" do
    balance_sheet = @family.balance_sheet
    balance_sheet.stubs(:syncing?).returns(false)
    base = dashboard_balance_sheet_cache_key(family: @family, balance_sheet: balance_sheet)

    @user.update!(preferences: (@user.preferences || {}).merge("always_expanded_account_groups" => [ "depository" ]))
    after_pref = dashboard_balance_sheet_cache_key(family: @family, balance_sheet: balance_sheet)
    assert_not_equal base, after_pref

    @family.accounts.visible.first!.touch
    assert_not_equal after_pref, dashboard_balance_sheet_cache_key(family: @family, balance_sheet: balance_sheet)
  end
end
