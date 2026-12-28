# frozen_string_literal: true

module IndianFinance
  # Formats numeric amounts using the Indian numbering system (Lakhs / Crores:
  # 12,34,567.89) or standard international grouping (1,234,567.89).
  module NumberFormatter
    module_function

    def format_inr(amount, indian_grouping: true, symbol: "₹")
      val = amount.to_f
      negative = val.negative?
      abs_val = val.abs
      formatted = format("%.2f", abs_val)
      int_part, dec_part = formatted.split(".")

      grouped = if indian_grouping && int_part.length > 3
                  last3 = int_part[-3, 3]
                  rest = int_part[0...-3]
                  rest_grouped = rest.reverse.scan(/.{1,2}/).join(",").reverse
                  "#{rest_grouped},#{last3}"
                else
                  int_part.reverse.scan(/.{1,3}/).join(",").reverse
                end

      prefix = negative ? "-" : ""
      "#{prefix}#{symbol}#{grouped}.#{dec_part}"
    end
  end
end
