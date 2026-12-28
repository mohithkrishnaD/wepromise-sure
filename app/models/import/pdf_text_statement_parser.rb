# frozen_string_literal: true

require "csv"
require "open3"
require "tempfile"

# Deterministic (no-AI) fallback parser for text-layer bank/card PDF statements.
# Uses poppler's `pdftotext -layout` to extract date-anchored transaction rows
# into CSV when local AI (Ollama) is not configured.
class Import::PdfTextStatementParser
  class ExtractionError < StandardError; end

  DATE_LINE_REGEX = %r{
    \A\s*
    (?<date>
      \d{1,2}[/-]\d{1,2}[/-]\d{2,4}
      | \d{4}-\d{2}-\d{2}
      | \d{1,2}\s+(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*[\s,-]+\d{2,4}
    )
    \s+(?<rest>.+)\z
  }ix

  AMOUNT_TOKEN_REGEX = /(?<![A-Za-z0-9])([+-]?(?:\d{1,3}(?:,\d{2,3})+|\d+)\.\d{2})(?:\s*(Cr|Dr))?(?![A-Za-z0-9])/i

  OPENING_OR_CLOSING_BALANCE_REGEX = /\A(?:opening|closing|brought\s*forward|carried\s*forward|balance\s*b\/f|balance\s*c\/f)\b/i

  def self.to_csv(pdf_bytes)
    new(pdf_bytes).to_csv
  end

  def initialize(pdf_bytes)
    @bytes = pdf_bytes.to_s.b
  end

  def to_csv
    text = extract_layout_text
    raise ExtractionError, "This PDF appears to be a scanned image (no text layer). Enable local AI (Ollama) in Settings to extract scanned PDFs." if text.strip.blank?

    rows = parse_transactions(text)
    raise ExtractionError, "Could not detect transaction rows automatically from this PDF without AI. Try exporting CSV/Excel from your bank or enabling local AI (Ollama)." if rows.empty?

    CSV.generate do |csv|
      csv << %w[Date Description Amount]
      rows.each { |r| csv << [ r[:date], r[:description], format("%.2f", r[:amount]) ] }
    end
  end

  private

    def extract_layout_text
      in_file = Tempfile.new([ "sure_pdf_text", ".pdf" ], binmode: true)
      in_file.write(@bytes)
      in_file.flush

      stdout, stderr, status = Open3.capture3("pdftotext", "-layout", in_file.path, "-")
      raise ExtractionError, "pdftotext failed: #{stderr.lines.first&.strip}" unless status.success?

      stdout.encode("UTF-8", invalid: :replace, undef: :replace)
    rescue Errno::ENOENT
      raise ExtractionError, "pdftotext is not installed."
    ensure
      in_file&.close!
    end

    def parse_transactions(text)
      candidates = []
      prev_balance = nil

      text.each_line do |raw_line|
        line = raw_line.strip
        next if line.empty?

        m = line.match(DATE_LINE_REGEX)
        next unless m

        date_str = m[:date].strip
        rest = m[:rest].strip
        amounts = rest.scan(AMOUNT_TOKEN_REGEX)
        next if amounts.empty?

        # Strip numeric tokens from description
        first_amt_pos = rest.index(AMOUNT_TOKEN_REGEX)
        desc = (first_amt_pos ? rest[0...first_amt_pos] : rest).gsub(/\s+/, " ").strip
        # Remove trailing secondary value date if present (e.g. HDFC Txn Date + Value Date)
        desc = desc.sub(%r{\s+\d{1,2}[/-]\d{1,2}[/-]\d{2,4}\z}, "").strip
        desc = "Transaction" if desc.blank?

        parsed_vals = amounts.map do |num_str, cr_dr|
          { value: num_str.delete(",").to_f, marker: cr_dr&.downcase }
        end

        if parsed_vals.size == 1 && desc.match?(OPENING_OR_CLOSING_BALANCE_REGEX)
          prev_balance = parsed_vals.first[:value]
          next
        end

        amount = resolve_signed_amount(parsed_vals, prev_balance, desc)
        prev_balance = parsed_vals.last[:value] if parsed_vals.size >= 2
        next if amount.nil? || amount.zero?

        candidates << { date: date_str, description: desc, amount: amount }
      end

      candidates
    end

    def resolve_signed_amount(parsed_vals, prev_balance, desc)
      # If there are 2+ numeric columns (e.g., Transaction Amount + Running Balance, or Debit + Credit + Balance),
      # the last column in Indian bank statements is typically the Running Balance.
      if parsed_vals.size >= 2
        balance = parsed_vals.last[:value]
        txn_val = parsed_vals[-2][:value].abs
        marker = parsed_vals[-2][:marker]

        if marker == "cr"
          return txn_val
        elsif marker == "dr"
          return -txn_val
        elsif prev_balance
          delta = (balance - prev_balance).round(2)
          return delta if (delta.abs - txn_val).abs < 0.05
        end

        return infer_sign_from_text(txn_val, desc)
      end

      single = parsed_vals.first
      return single[:value].abs if single[:marker] == "cr"
      return -single[:value].abs if single[:marker] == "dr"
      return single[:value] if single[:value].negative?

      infer_sign_from_text(single[:value], desc)
    end

    def infer_sign_from_text(abs_val, desc)
      if desc.match?(/\b(cr|credit|refund|cashback|salary|interest|deposit|received)\b/i)
        abs_val
      else
        -abs_val
      end
    end
end
