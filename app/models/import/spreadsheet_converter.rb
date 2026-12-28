# frozen_string_literal: true

require "csv"
require "date"
require "nokogiri"
require "open3"
require "stringio"
require "tempfile"
require "zip"

# Converts Excel (.xlsx, .xls) and HTML-table/TSV bank exports into clean UTF-8 CSV
# compatible with Sure's TransactionImport / TradeImport / AccountImport flows.
class Import::SpreadsheetConverter
  class ConversionError < StandardError; end

  MAX_UNCOMPRESSED_XML_BYTES = 50.megabytes
  OLE2_MAGIC = "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b
  ZIP_MAGIC = "PK\x03\x04".b
  EXCEL_EPOCH = Date.new(1899, 12, 30)

  # Standard Excel built-in date numFmtIds
  BUILTIN_DATE_FORMAT_IDS = (14..22).to_a + (45..47).to_a

  HEADER_KEYWORDS = %w[
    date txn value narration description particulars remarks merchant payee
    amount debit credit withdrawal deposit balance chq ref reference mode category
  ].freeze

  DEBIT_HEADER_REGEX = /\b(debit|withdrawal|withdrawals|dr|paid\s*out)\b/i
  CREDIT_HEADER_REGEX = /\b(credit|deposit|deposits|cr|paid\s*in)\b/i
  UNIFIED_AMOUNT_REGEX = /\A(amount|txn\s*amount|transaction\s*amount)\z/i
  DATE_HEADER_REGEX = /\bdate\b/i

  def self.spreadsheet_file?(filename:, content_type: nil, bytes: nil)
    ext = File.extname(filename.to_s).downcase
    return true if ext.in?(%w[.xlsx .xls])
    return true if content_type.to_s.downcase.in?(%w[
      application/vnd.openxmlformats-officedocument.spreadsheetml.sheet
      application/vnd.ms-excel
    ])
    return true if bytes.present? && (bytes.b.start_with?(ZIP_MAGIC) || bytes.b.start_with?(OLE2_MAGIC))

    false
  end

  def self.to_csv(bytes, filename: "upload.xlsx")
    new(bytes, filename: filename).to_csv
  end

  def initialize(bytes, filename: "upload.xlsx")
    @bytes = bytes.to_s.b
    @filename = filename.to_s
  end

  def to_csv
    rows = extract_rows
    raise ConversionError, "No tabular data found in spreadsheet." if rows.empty?

    normalized = normalize_rows(rows)
    raise ConversionError, "No transaction rows found in spreadsheet." if normalized.size < 2

    CSV.generate(force_quotes: false) do |csv|
      normalized.each { |row| csv << row }
    end
  end

  private

    def extract_rows
      ext = File.extname(@filename).downcase

      if @bytes.start_with?(ZIP_MAGIC) || (ext == ".xlsx" && !@bytes.start_with?(OLE2_MAGIC))
        parse_xlsx
      elsif @bytes.start_with?(OLE2_MAGIC)
        parse_binary_xls
      elsif html_table_bytes?(@bytes)
        parse_html_table(@bytes)
      elsif ext == ".xls"
        parse_delimited_text(@bytes)
      else
        raise ConversionError, "Unsupported spreadsheet format."
      end
    end

    def parse_xlsx
      entries = {}
      Zip::InputStream.open(StringIO.new(@bytes)) do |io|
        while (entry = io.get_next_entry)
          next if entry.directory?
          next unless entry.name.start_with?("xl/")
          raise ConversionError, "Spreadsheet XML exceeds size limit." if entry.size > MAX_UNCOMPRESSED_XML_BYTES

          entries[entry.name] = io.read(MAX_UNCOMPRESSED_XML_BYTES)
        end
      end

      shared_strings = parse_xlsx_shared_strings(entries["xl/sharedStrings.xml"])
      date_style_indices = parse_xlsx_date_styles(entries["xl/styles.xml"])
      sheet_paths = resolve_xlsx_sheet_paths(entries)
      raise ConversionError, "No worksheets found in .xlsx file." if sheet_paths.empty?

      best_rows = []
      sheet_paths.each do |path|
        xml = entries[path]
        next unless xml

        rows = parse_xlsx_sheet(xml, shared_strings, date_style_indices)
        best_rows = rows if rows.size > best_rows.size
      end
      best_rows
    rescue Zip::Error => e
      raise ConversionError, "Invalid .xlsx archive: #{e.message}"
    end

    def parse_xlsx_shared_strings(xml)
      return [] unless xml

      doc = Nokogiri::XML(xml)
      doc.remove_namespaces!
      doc.xpath("//si").map do |si|
        si.xpath(".//t").map(&:text).join
      end
    end

    def parse_xlsx_date_styles(xml)
      return Set.new unless xml

      doc = Nokogiri::XML(xml)
      doc.remove_namespaces!

      custom_date_formats = Set.new
      doc.xpath("//numFmts/numFmt").each do |fmt|
        id = fmt["numFmtId"].to_i
        code = fmt["formatCode"].to_s.gsub(/\[[^\]]*\]/, "").gsub(/"[^"]*"/, "")
        if code.match?(/[dy]/i) && code.match?(/[md]/i) && !code.include?("#") && !code.include?("0.0")
          custom_date_formats.add(id)
        end
      end

      date_style_indices = Set.new
      doc.xpath("//cellXfs/xf").each_with_index do |xf, idx|
        num_fmt_id = xf["numFmtId"].to_i
        if BUILTIN_DATE_FORMAT_IDS.include?(num_fmt_id) || custom_date_formats.include?(num_fmt_id)
          date_style_indices.add(idx)
        end
      end
      date_style_indices
    end

    def resolve_xlsx_sheet_paths(entries)
      rels_xml = entries["xl/_rels/workbook.xml.rels"]
      wb_xml = entries["xl/workbook.xml"]

      if rels_xml && wb_xml
        rels_doc = Nokogiri::XML(rels_xml)
        rels_doc.remove_namespaces!
        rel_map = {}
        rels_doc.xpath("//Relationship").each do |rel|
          target = rel["Target"].to_s.sub(%r{\A/+}, "")
          target = "xl/#{target}" unless target.start_with?("xl/")
          rel_map[rel["Id"]] = target
        end

        wb_doc = Nokogiri::XML(wb_xml)
        wb_doc.remove_namespaces!
        paths = wb_doc.xpath("//sheets/sheet").filter_map do |sheet|
          rid = sheet["id"] || sheet["r:id"]
          rel_map[rid]
        end
        return paths if paths.any?
      end

      entries.keys.select { |k| k.match?(%r{\Axl/worksheets/sheet\d+\.xml\z}) }.sort
    end

    def parse_xlsx_sheet(xml, shared_strings, date_style_indices)
      doc = Nokogiri::XML(xml)
      doc.remove_namespaces!

      rows = []
      doc.xpath("//sheetData/row").each do |row_node|
        row = []
        row_node.xpath("./c").each do |cell|
          ref = cell["r"].to_s
          col_idx = ref.present? ? col_letters_to_index(ref.gsub(/\d+/, "")) : row.length
          row.fill("", row.length...col_idx) if col_idx > row.length

          type = cell["t"].to_s
          style_idx = cell["s"].to_i
          value = case type
          when "s"
            idx = cell.at_xpath("./v")&.text&.to_i
            idx ? shared_strings[idx].to_s : ""
          when "inlineStr"
            cell.xpath("./is//t").map(&:text).join
          when "b"
            cell.at_xpath("./v")&.text == "1" ? "TRUE" : "FALSE"
          when "str", "e"
            cell.at_xpath("./v")&.text.to_s
          else
            raw = cell.at_xpath("./v")&.text.to_s
            if raw.present? && cell["s"].present? && date_style_indices.include?(style_idx) && raw.match?(/\A\d+(?:\.\d+)?\z/)
              excel_serial_to_iso(raw.to_f)
            else
              raw
            end
          end

          row[col_idx] = clean_cell(value)
        end
        rows << row unless row.all?(&:blank?)
      end
      rows
    end

    def col_letters_to_index(letters)
      letters.upcase.chars.reduce(0) { |acc, ch| acc * 26 + (ch.ord - 64) } - 1
    end

    def excel_serial_to_iso(serial)
      days = serial.floor
      return "" if days <= 0 || days > 100_000

      (EXCEL_EPOCH + days).iso8601
    rescue RangeError, ArgumentError
      serial.to_s
    end

    def parse_binary_xls
      in_file = Tempfile.new([ "sure_xls", ".xls" ], binmode: true)
      in_file.write(@bytes)
      in_file.flush

      py_script = <<~PY
        import csv, sys, xlrd
        wb = xlrd.open_workbook(sys.argv[1])
        best = max(wb.sheets(), key=lambda s: s.nrows)
        w = csv.writer(sys.stdout)
        for r in range(best.nrows):
          out = []
          for c in range(best.ncols):
            cell = best.cell(r, c)
            if cell.ctype == xlrd.XL_CELL_DATE:
              dt = xlrd.xldate_as_datetime(cell.value, wb.datemode)
              out.append(dt.strftime("%Y-%m-%d"))
            elif cell.ctype == xlrd.XL_CELL_NUMBER:
              val = cell.value
              out.append(str(int(val)) if val.is_integer() else f"{val:.2f}")
            else:
              out.append(str(cell.value).strip())
          w.writerow(out)
      PY

      stdout, stderr, status = Open3.capture3("python3", "-c", py_script, in_file.path)
      raise ConversionError, "Failed to read legacy .xls file: #{stderr.lines.first&.strip}" unless status.success?

      CSV.parse(stdout.encode("UTF-8", invalid: :replace, undef: :replace))
    rescue Errno::ENOENT
      raise ConversionError, "Legacy binary .xls parser (python3/xlrd) is not installed. Please save as .xlsx or .csv."
    ensure
      in_file&.close!
    end

    def html_table_bytes?(bytes)
      sample = bytes.byteslice(0, 4096).to_s.encode("UTF-8", invalid: :replace, undef: :replace)
      sample.match?(/<(?:html|table|tr|tbody)\b/i)
    end

    def parse_html_table(bytes)
      utf8 = bytes.dup.force_encoding("UTF-8").scrub
      doc = Nokogiri::HTML(utf8)
      tables = doc.css("table")
      raise ConversionError, "No table found inside .xls HTML document." if tables.empty?

      best_rows = []
      tables.each do |table|
        rows = table.css("tr").filter_map do |tr|
          cells = tr.css("th, td").map { |td| clean_cell(td.text) }
          cells unless cells.all?(&:blank?)
        end
        best_rows = rows if rows.size > best_rows.size
      end
      best_rows
    end

    def parse_delimited_text(bytes)
      utf8 = bytes.dup.force_encoding("UTF-8").scrub.delete_prefix("\uFEFF").gsub(/\r\n?/, "\n")
      first_non_blank = utf8.lines.find { |l| l.strip.present? }.to_s
      col_sep = first_non_blank.count("\t") >= first_non_blank.count(",") ? "\t" : ","
      CSV.parse(utf8, col_sep: col_sep, liberal_parsing: true).map { |r| r.map { |c| clean_cell(c) } }
    end

    def clean_cell(val)
      val.to_s.encode("UTF-8", invalid: :replace, undef: :replace).gsub(/\u00A0/, " ").strip
    end

    def normalize_rows(rows)
      cleaned = rows.map { |r| r.map { |c| clean_cell(c) } }.reject { |r| r.all?(&:blank?) }
      return [] if cleaned.empty?

      header_idx = detect_header_row_index(cleaned)
      table = cleaned[header_idx..]
      return [] if table.size < 2

      headers = normalize_headers(table.first)
      width = headers.size
      data_rows = table[1..].map do |row|
        padded = row.first(width)
        padded.fill("", padded.length...width) if padded.length < width
        padded
      end

      # Drop trailing summary/disclaimer rows that have no date value when a date column exists
      date_idx = headers.index { |h| h.match?(DATE_HEADER_REGEX) }
      if date_idx
        while data_rows.any? && data_rows.last[date_idx].blank?
          data_rows.pop
        end
      end

      synthesize_split_debit_credit!(headers, data_rows)
      [ headers ] + data_rows
    end

    def detect_header_row_index(rows)
      best_idx = 0
      best_score = -1

      rows.first(40).each_with_index do |row, idx|
        non_blank = row.reject(&:blank?)
        next if non_blank.size < 2

        keyword_hits = non_blank.count do |cell|
          words = cell.downcase.scan(/[a-z]+/)
          (words & HEADER_KEYWORDS).any?
        end

        score = keyword_hits * 10 + (non_blank.size >= 3 ? 2 : 0)
        if keyword_hits >= 2 && score > best_score
          best_score = score
          best_idx = idx
        end
      end

      best_score > 0 ? best_idx : 0
    end

    def normalize_headers(raw_headers)
      # Trim trailing empty headers
      trimmed = raw_headers.dup
      trimmed.pop while trimmed.any? && trimmed.last.blank?
      trimmed = [ "Column 1" ] if trimmed.empty?

      seen = Hash.new(0)
      trimmed.each_with_index.map do |h, idx|
        base = h.presence || "Column #{idx + 1}"
        seen[base] += 1
        seen[base] == 1 ? base : "#{base} (#{seen[base]})"
      end
    end

    # Indian bank statements (HDFC, SBI, ICICI, Axis, Kotak) typically split
    # Debit/Withdrawal and Credit/Deposit into separate columns. Synthesize a
    # unified signed Amount column (credit positive, debit negative) when absent.
    def synthesize_split_debit_credit!(headers, data_rows)
      return if headers.any? { |h| h.match?(UNIFIED_AMOUNT_REGEX) }

      debit_idx = headers.index { |h| h.match?(DEBIT_HEADER_REGEX) }
      credit_idx = headers.index { |h| h.match?(CREDIT_HEADER_REGEX) }
      return unless debit_idx && credit_idx && debit_idx != credit_idx

      headers << "Amount"
      data_rows.each do |row|
        debit = parse_numeric(row[debit_idx])
        credit = parse_numeric(row[credit_idx])
        amount = if credit && credit.nonzero?
          format("%.2f", credit.abs)
        elsif debit && debit.nonzero?
          format("-%.2f", debit.abs)
        elsif credit == 0.0 && debit == 0.0
          "0.00"
        else
          ""
        end
        row << amount
      end
    end

    def parse_numeric(str)
      cleaned = str.to_s.gsub(/[₹$€£,\s]/, "").gsub(/\((.+)\)/, '-\1')
      return nil if cleaned.blank? || !cleaned.match?(/\A-?\d+(?:\.\d+)?\z/)

      cleaned.to_f
    end
end
