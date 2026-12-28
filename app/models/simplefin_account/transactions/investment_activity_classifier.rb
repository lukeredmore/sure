class SimplefinAccount::Transactions::InvestmentActivityClassifier
  SWEEP_IN_PATTERN = /\bpurchase into core account\b|\bsweep in\b/i
  SWEEP_OUT_PATTERN = /\bredemption from core account\b|\bsweep out\b/i
  REINVESTMENT_PATTERN = /\breinvestment\b/i
  BUY_PATTERN = /\byou bought\b|\binvestment buy\b|\bbuy\s+[\d.,]+\s+shares?\b/i
  SELL_PATTERN = /\byou sold\b|\bsell\s+[\d.,]+\s+shares?\b|\bredemption payout\b/i
  ZERO_TRANSFER_PATTERN = /\btransfer\s*(?:out|in)\b/i
  NON_TRADE_OUTFLOW_PATTERN = /\b(?:fee|tax|withholding|federal|medicare|social security|fli|mli|withdrawal|distribution|ach|wire|transfer)\b/i

  def initialize(transactions: [], holdings: [])
    @inflow_pairs = Set.new
    @inflow_descriptions = Set.new
    @holding_descriptions = Set.new

    Array(transactions).each do |tx|
      next unless tx.is_a?(Hash)

      data = tx.with_indifferent_access
      raw_amount = parse_decimal(data[:amount])
      next unless raw_amount&.positive?

      norm_desc = normalize_text(data[:description])
      next if norm_desc.blank?

      tx_date = extract_date(data)
      @inflow_pairs << [ tx_date, norm_desc, raw_amount ] if tx_date
      @inflow_descriptions << norm_desc
    end

    Array(holdings).each do |holding|
      next unless holding.is_a?(Hash)

      data = holding.with_indifferent_access
      norm_desc = normalize_text(data[:description])
      @holding_descriptions << norm_desc if norm_desc.present?
    end
  end

  # Identifies internal brokerage activity from SimpleFIN's flat transaction
  # feed so trades, sweeps, reinvestment buy legs, and zero-dollar transfers
  # are skipped instead of duplicating holdings/trades or cluttering Transactions.
  #
  # @param amount [BigDecimal] Sure-signed amount (positive = outflow, negative = inflow)
  # @param date [Date] Entry date
  # @return [String, nil] Matched activity label when internal, or nil to import normally
  def classify(amount:, date:, payee: nil, description: nil, memo: nil)
    text = [ payee, description, memo ].compact.join(" ")

    return "Sweep In" if SWEEP_IN_PATTERN.match?(text)
    return "Sweep Out" if SWEEP_OUT_PATTERN.match?(text)
    return "Reinvestment" if amount.positive? && REINVESTMENT_PATTERN.match?(text)
    return "Buy" if BUY_PATTERN.match?(text)
    return "Sell" if SELL_PATTERN.match?(text)
    return "Transfer" if amount.zero? && ZERO_TRANSFER_PATTERN.match?(text)

    if amount.positive?
      norm_desc = normalize_text(description)
      if norm_desc.present?
        return "Reinvestment" if @inflow_pairs.include?([ date, norm_desc, amount ])
        return "Buy" if security_buy_outflow?(norm_desc)
      end
    end

    nil
  end

  private

    def security_buy_outflow?(norm_desc)
      return false if NON_TRADE_OUTFLOW_PATTERN.match?(norm_desc)
      return true if @inflow_descriptions.include?(norm_desc)

      @holding_descriptions.any? do |hd|
        norm_desc == hd ||
          (hd.length >= 10 && norm_desc.start_with?(hd)) ||
          (norm_desc.length >= 10 && hd.start_with?(norm_desc))
      end
    end

    def extract_date(data)
      posted = data[:posted]
      unless posted == 0 || posted == "0"
        parsed = Simplefin::DateUtils.parse_provider_date(posted)
        return parsed if parsed
      end

      Simplefin::DateUtils.parse_provider_date(data[:transacted_at])
    end

    def parse_decimal(value)
      case value
      when String
        BigDecimal(value)
      when Numeric
        BigDecimal(value.to_s)
      end
    rescue ArgumentError
      nil
    end

    def normalize_text(str)
      str.to_s.downcase.gsub(/\s+/, " ").strip
    end
end
