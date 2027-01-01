# A bounded monthly projection of Sure's existing reporting calculations.
# The client never needs to download transaction history to reproduce these rules.
class IncomeStatement::CashFlow
  def self.period_pair(family:, month:, as_of:, period_mode: "calendar")
    if period_mode == "budget" && family.uses_custom_month_start?
      current_budget_start, = Budget.period_for(as_of, family: family)
      offset = (month.year * 12 + month.month) - (as_of.year * 12 + as_of.month)
      anchor = Date.new(current_budget_start.year, current_budget_start.month, 1) >> offset
      curr_start = family.month_start_date_for_month(anchor.year, anchor.month)
      curr_start, curr_full_end = Budget.period_for(curr_start, family: family)
      current_period = Period.custom(start_date: curr_start, end_date: [ curr_full_end, as_of ].min)
      prev_anchor = anchor << 1
      prev_start = family.month_start_date_for_month(prev_anchor.year, prev_anchor.month)
      prev_start, prev_end = Budget.period_for(prev_start, family: family)
      previous_period = Period.custom(start_date: prev_start, end_date: prev_end)
      [ current_period, previous_period ]
    else
      previous_month = month.prev_month
      [
        Period.custom(start_date: month, end_date: [ month.end_of_month, as_of ].min),
        Period.custom(start_date: previous_month, end_date: previous_month.end_of_month)
      ]
    end
  end

  def initialize(statement, month:, as_of: Date.current, time_zone: Time.zone.tzinfo.identifier, include_sankey: false, period_mode: "calendar")
    raise ArgumentError, "month must be a non-future first day" unless month.day == 1 && month <= as_of

    @statement = statement
    @month = month
    @as_of = as_of
    @time_zone = time_zone
    @include_sankey = include_sankey
    @period_mode = period_mode
  end

  def as_json(*)
    current_period, previous_period = self.class.period_pair(
      family: @statement.family,
      month: @month,
      as_of: @as_of,
      period_mode: @period_mode
    )
    totals = @statement.totals_for(current_period)
    income = totals.income_money.amount
    spending = totals.expense_money.amount
    current = cumulative_series(current_period)
    previous = cumulative_series(previous_period)
    comparison_day = @month == @as_of.beginning_of_month ? [ current.size, previous.size ].min : previous.size
    previous_total = previous.fetch(comparison_day - 1).fetch(:amount).to_d
    current_total = current.last.fetch(:amount).to_d

    result = {
      month: @month.iso8601, as_of: @as_of.iso8601, time_zone: @time_zone,
      currency: @statement.family.currency,
      period: period_json(current_period), income: decimal(income), spending: decimal(spending),
      net_savings: decimal(income - spending),
      savings_rate: income.positive? ? decimal(((income - spending) / income * 100).round(4)) : nil,
      spending_comparison: {
        previous_period: period_json(previous_period),
        current_total: decimal(current_total), comparison_total: decimal(previous_total),
        comparison_end_date: previous.fetch(comparison_day - 1).fetch(:date),
        delta: decimal(current_total - previous_total), current: current, previous: previous
      }
    }
    result[:sankey] = IncomeStatement::Sankey.new(@statement, period: current_period).as_json if @include_sankey
    result
  end

  private
    def cumulative_series(period)
      daily = @statement.daily_expense_series(period: period).index_by(&:date)
      cumulative = BigDecimal("0")
      period.date_range.map do |date|
        cumulative += daily[date]&.total || 0
        { date: date.iso8601, amount: decimal(cumulative) }
      end
    end

    def period_json(period)
      { start_date: period.start_date.iso8601, end_date: period.end_date.iso8601 }
    end

    def decimal(value)
      value.to_d.to_s("F")
    end
end
