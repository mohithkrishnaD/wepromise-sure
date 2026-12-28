# frozen_string_literal: true

module IndianWealth
  # Parses decrypted CAMS / KFintech Consolidated Account Statement (CAS) PDF text
  # into mutual fund folios/holdings and provides pure-Ruby XIRR calculation.
  class CasParser
    FOLIO_RE = /Folio\s+No[:\s]+([0-9\/A-Za-z-]+)/i
    CLOSING_RE = /Closing\s+Unit\s+Balance[:\s]+([\d,]+\.\d+)/i
    NAV_RE = /NAV\s+on\s+[\dA-Za-z-]+[:\s]+(?:INR|Rs\.?|₹)?\s*([\d,]+\.\d+)/i
    COST_RE = /Total\s+Cost\s+Value[:\s]+(?:INR|Rs\.?|₹)?\s*([\d,]+\.\d+)/i
    MARKET_RE = /Market\s+Value\s+on\s+[\dA-Za-z-]+[:\s]+(?:INR|Rs\.?|₹)?\s*([\d,]+\.\d+)/i

    def self.parse_text(text)
      folios = []
      current = nil

      text.to_s.each_line do |raw|
        line = raw.strip
        next if line.empty?

        if (m = line.match(FOLIO_RE))
          folios << current if current && current[:units].to_f.positive?
          current = {
            folio: m[1].strip,
            scheme: nil,
            units: 0.0,
            nav: 0.0,
            cost_value: 0.0,
            market_value: 0.0
          }
          next
        end

        next unless current

        if current[:scheme].nil? && line.length > 8 && line.match?(/Fund|Plan|Growth|Direct|Regular/i)
          current[:scheme] = line.gsub(/\s+/, " ").slice(0, 140)
        end

        current[:units] = parse_num(Regexp.last_match(1)) if line.match(CLOSING_RE)
        current[:nav] = parse_num(Regexp.last_match(1)) if line.match(NAV_RE)
        current[:cost_value] = parse_num(Regexp.last_match(1)) if line.match(COST_RE)
        current[:market_value] = parse_num(Regexp.last_match(1)) if line.match(MARKET_RE)
      end

      folios << current if current && current[:units].to_f.positive?

      folios.map do |f|
        mkt = f[:market_value].positive? ? f[:market_value] : (f[:units] * f[:nav]).round(2)
        gain = (mkt - f[:cost_value]).round(2)
        f.merge(market_value: mkt.round(2), unrealized_gain: gain)
      end
    end

    # Calculates annualized XIRR using Newton-Raphson.
    # cashflows: array of [amount, Date] (investments negative, redemption/value positive).
    def self.xirr(cashflows, guess: 0.12)
      flows = Array(cashflows).map { |amt, dt| [ amt.to_f, dt.is_a?(Date) ? dt : Date.parse(dt.to_s) ] }
      return nil if flows.size < 2

      has_pos = flows.any? { |a, _| a.positive? }
      has_neg = flows.any? { |a, _| a.negative? }
      return nil unless has_pos && has_neg

      t0 = flows.map(&:last).min
      rate = guess.to_f

      100.times do
        npv = 0.0
        d_npv = 0.0
        flows.each do |amt, dt|
          years = (dt - t0).to_f / 365.0
          denom = (1.0 + rate)**years
          return nil if denom.zero? || denom.nan? || denom.infinite?

          npv += amt / denom
          d_npv -= (years * amt) / (denom * (1.0 + rate))
        end

        return (rate * 100.0).round(2) if npv.abs < 1e-6
        break if d_npv.abs < 1e-10

        next_rate = rate - (npv / d_npv)
        next_rate = -0.99 if next_rate <= -1.0
        return (next_rate * 100.0).round(2) if (next_rate - rate).abs < 1e-7

        rate = next_rate
      end

      (rate * 100.0).round(2)
    end

    def self.parse_num(str)
      str.to_s.delete(",").to_f
    end
  end
end
