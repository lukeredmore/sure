require "test_helper"

class SimplefinAccount::Transactions::InvestmentActivityClassifierTest < ActiveSupport::TestCase
  test "classifies Fidelity sweeps, trades, CD redemptions, and reinvestment outflows" do
    classifier = SimplefinAccount::Transactions::InvestmentActivityClassifier.new
    date = Date.new(2026, 11, 16)

    assert_result "Sell", "funds_movement", classifier.classify(
      amount: BigDecimal("-7020.12"),
      date: date,
      payee: "Amazon",
      description: "YOU SOLD VSP26111600000026001 AMAZON.COM INC (AMZN) (Cash)"
    )

    assert_result "Buy", "funds_movement", classifier.classify(
      amount: BigDecimal("7000.00"),
      date: Date.new(2026, 11, 2),
      payee: "Investment Buy",
      description: "YOU BOUGHT FACT SHEET TO FOLLOW MORGAN STANLEY PRIVATE BK NATL CD 4.90000% 11/06/2028 (Cash)"
    )

    assert_result "Buy", "funds_movement", classifier.classify(
      amount: BigDecimal("0.00"),
      date: date,
      payee: "Amazon",
      description: "YOU BOUGHT RSU#### AMAZON.COM INC (AMZN) (Cash)"
    )

    assert_result "Sweep In", "funds_movement", classifier.classify(
      amount: BigDecimal("4881.94"),
      date: Date.new(2026, 11, 17),
      payee: "Into Core Account Cash",
      description: "PURCHASE INTO CORE ACCOUNT CASH (315994103) (Cash)"
    )

    assert_result "Sweep Out", "funds_movement", classifier.classify(
      amount: BigDecimal("-7000.00"),
      date: Date.new(2026, 11, 4),
      payee: "Redemption From Core Account Cash",
      description: "REDEMPTION FROM CORE ACCOUNT CASH (315994103) (Cash)"
    )

    assert_result "Sell", "funds_movement", classifier.classify(
      amount: BigDecimal("-6000.00"),
      date: Date.new(2026, 10, 29),
      payee: "Redemption Payout Bank of America Na Cash",
      description: "REDEMPTION PAYOUT BANK OF AMERICA NA CD 3.80000% 10/29/2026 (Cash)"
    )

    assert_result "Reinvestment", "funds_movement", classifier.classify(
      amount: BigDecimal("5.44"),
      date: Date.new(2026, 11, 30),
      payee: "Reinvestment Cash",
      description: "REINVESTMENT CASH (315994103) (Cash)"
    )
  end

  test "classifies Vanguard paired reinvestment legs and standalone fund buys while keeping dividends" do
    txns = [
      {
        "posted" => "2026-12-23",
        "amount" => "424.98",
        "payee" => "Vanguard",
        "description" => "VANGUARD LIFESTRATEGY 80/20"
      },
      {
        "posted" => "2026-12-23",
        "amount" => "-424.98",
        "payee" => "Vanguard",
        "description" => "VANGUARD LIFESTRATEGY 80/20"
      },
      {
        "posted" => "2026-12-02",
        "amount" => "-250.00",
        "payee" => "Vanguard",
        "description" => "VANGUARD LIFESTRATEGY 80/20"
      }
    ]
    holdings = [
      { "description" => "Vanguard LifeStrategy 20/80 Fund" }
    ]

    classifier = SimplefinAccount::Transactions::InvestmentActivityClassifier.new(
      transactions: txns,
      holdings: holdings
    )

    assert_nil classifier.classify(
      amount: BigDecimal("-424.98"),
      date: Date.new(2026, 12, 23),
      payee: "Vanguard",
      description: "VANGUARD LIFESTRATEGY 80/20"
    )

    assert_result "Reinvestment", "funds_movement", classifier.classify(
      amount: BigDecimal("424.98"),
      date: Date.new(2026, 12, 23),
      payee: "Vanguard",
      description: "VANGUARD LIFESTRATEGY 80/20"
    )

    assert_result "Buy", "funds_movement", classifier.classify(
      amount: BigDecimal("250.00"),
      date: Date.new(2026, 12, 2),
      payee: "Vanguard",
      description: "VANGUARD LIFESTRATEGY 80/20"
    )

    assert_result "Buy", "funds_movement", classifier.classify(
      amount: BigDecimal("250.00"),
      date: Date.new(2026, 12, 2),
      payee: "Vanguard",
      description: "VANGUARD LIFESTRATEGY 20/80"
    )
  end

  test "classifies Robinhood share buys and 401k zero transferOut rows" do
    classifier = SimplefinAccount::Transactions::InvestmentActivityClassifier.new

    assert_result "Buy", "funds_movement", classifier.classify(
      amount: BigDecimal("500.00"),
      date: Date.new(2026, 11, 13),
      payee: "Nvidia",
      description: "buy 3.021056 shares of NVIDIA for $165.50 each"
    )

    assert_result "Transfer", "funds_movement", classifier.classify(
      amount: BigDecimal("0.00"),
      date: Date.new(2026, 12, 1),
      payee: "Transferout",
      description: "transferOut"
    )

    assert_nil classifier.classify(
      amount: BigDecimal("-0.92"),
      date: Date.new(2026, 12, 7),
      payee: "Dividend",
      description: "Cash dividend of $0.92 from QCOM"
    )

    assert_nil classifier.classify(
      amount: BigDecimal("-163.65"),
      date: Date.new(2026, 11, 24),
      payee: "Robinhood",
      description: "ACH deposit of $163.65 into Robinhood Brokerage account ending in 0490"
    )

    assert_nil classifier.classify(
      amount: BigDecimal("-4103.37"),
      date: Date.new(2026, 12, 1),
      payee: "Contribution",
      description: "contribution"
    )
  end

  test "does not misclassify dividends, interest, tax withholdings, or fees" do
    classifier = SimplefinAccount::Transactions::InvestmentActivityClassifier.new(
      transactions: [
        { "posted" => "2026-11-30", "amount" => "10.00", "description" => "Vanguard Advisory Fee Fund" }
      ],
      holdings: [
        { "description" => "Vanguard Advisory Fee Fund" }
      ]
    )

    assert_nil classifier.classify(
      amount: BigDecimal("-1.49"),
      date: Date.new(2026, 12, 22),
      payee: "Dividend",
      description: "Dividend Reinvestment",
      memo: "Dividend Reinvestment"
    )

    assert_nil classifier.classify(
      amount: BigDecimal("-5.44"),
      date: Date.new(2026, 11, 30),
      payee: "Interest Income",
      description: "INTEREST EARNED CASH (315994103) (Cash)"
    )

    assert_nil classifier.classify(
      amount: BigDecimal("1544.46"),
      date: Date.new(2026, 11, 16),
      payee: "Journaled Rsu Federal Incom Cash",
      description: "JOURNALED RSU US Federal Incom (Cash)"
    )

    assert_nil classifier.classify(
      amount: BigDecimal("15.00"),
      date: Date.new(2026, 11, 30),
      payee: "Vanguard",
      description: "Vanguard Advisory Fee Fund"
    )
  end

  private

    def assert_result(expected_label, expected_kind, result)
      assert_not_nil result
      assert_equal expected_label, result.label
      assert_equal expected_kind, result.kind
    end
end
