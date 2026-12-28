# frozen_string_literal: true

require "test_helper"
require "zip"

class Import::SpreadsheetConverterTest < ActiveSupport::TestCase
  test "converts xlsx with bank banner rows, excel serial dates, and split debit/credit columns" do
    xlsx_bytes = build_sample_xlsx

    csv_str = Import::SpreadsheetConverter.to_csv(xlsx_bytes, filename: "hdfc_statement.xlsx")
    parsed = CSV.parse(csv_str, headers: true)

    assert_equal %w[Date Narration Withdrawal\ Amt. Deposit\ Amt. Closing\ Balance Amount], parsed.headers
    assert_equal 2, parsed.length

    assert_equal "2025-01-21", parsed[0]["Date"]
    assert_equal "UPI-SWIGGY-BANGALORE", parsed[0]["Narration"]
    assert_equal "-450.00", parsed[0]["Amount"]

    assert_equal "2025-01-22", parsed[1]["Date"]
    assert_equal "NEFT-SALARY", parsed[1]["Narration"]
    assert_equal "50000.00", parsed[1]["Amount"]
  end

  test "converts html table saved as xls" do
    html = <<~HTML
      <html><body>
        <table>
          <tr><td colspan="4">Account Statement: XX1234</td></tr>
          <tr><th>Txn Date</th><th>Particulars</th><th>Debit</th><th>Credit</th></tr>
          <tr><td>14/12/2026</td><td>ZOMATO</td><td>320.50</td><td></td></tr>
          <tr><td>15/12/2026</td><td>REFUND</td><td></td><td>150.00</td></tr>
        </table>
      </body></html>
    HTML

    csv_str = Import::SpreadsheetConverter.to_csv(html, filename: "icici.xls")
    parsed = CSV.parse(csv_str, headers: true)

    assert_equal 2, parsed.length
    assert_equal "-320.50", parsed[0]["Amount"]
    assert_equal "150.00", parsed[1]["Amount"]
  end

  test "converts tab-separated xls" do
    tsv = "Date\tDescription\tAmount\n2026-12-10\tCoffee\t-120.00\n"
    csv_str = Import::SpreadsheetConverter.to_csv(tsv, filename: "export.xls")
    parsed = CSV.parse(csv_str, headers: true)

    assert_equal 1, parsed.length
    assert_equal "Coffee", parsed[0]["Description"]
    assert_equal "-120.00", parsed[0]["Amount"]
  end

  private

    def build_sample_xlsx
      io = Zip::OutputStream.write_buffer do |zip|
        zip.put_next_entry("xl/sharedStrings.xml")
        zip.write(<<~XML)
          <?xml version="1.0" encoding="UTF-8"?>
          <sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="7" uniqueCount="7">
            <si><t>HDFC BANK STATEMENT</t></si>
            <si><t>Date</t></si>
            <si><t>Narration</t></si>
            <si><t>Withdrawal Amt.</t></si>
            <si><t>Deposit Amt.</t></si>
            <si><t>Closing Balance</t></si>
            <si><t>UPI-SWIGGY-BANGALORE</t></si>
          </sst>
        XML

        zip.put_next_entry("xl/styles.xml")
        zip.write(<<~XML)
          <?xml version="1.0" encoding="UTF-8"?>
          <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
            <cellXfs count="2">
              <xf numFmtId="0"/>
              <xf numFmtId="14"/>
            </cellXfs>
          </styleSheet>
        XML

        zip.put_next_entry("xl/workbook.xml")
        zip.write(<<~XML)
          <?xml version="1.0" encoding="UTF-8"?>
          <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
            <sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets>
          </workbook>
        XML

        zip.put_next_entry("xl/_rels/workbook.xml.rels")
        zip.write(<<~XML)
          <?xml version="1.0" encoding="UTF-8"?>
          <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
          </Relationships>
        XML

        # Excel serial 45678 = 2025-01-21, 45679 = 2025-01-22
        zip.put_next_entry("xl/worksheets/sheet1.xml")
        zip.write(<<~XML)
          <?xml version="1.0" encoding="UTF-8"?>
          <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
            <sheetData>
              <row r="1"><c r="A1" t="s"><v>0</v></c></row>
              <row r="2">
                <c r="A2" t="s"><v>1</v></c>
                <c r="B2" t="s"><v>2</v></c>
                <c r="C2" t="s"><v>3</v></c>
                <c r="D2" t="s"><v>4</v></c>
                <c r="E2" t="s"><v>5</v></c>
              </row>
              <row r="3">
                <c r="A3" s="1"><v>45678</v></c>
                <c r="B3" t="s"><v>6</v></c>
                <c r="C3"><v>450</v></c>
                <c r="E3"><v>9550</v></c>
              </row>
              <row r="4">
                <c r="A4" s="1"><v>45679</v></c>
                <c r="B4" t="inlineStr"><is><t>NEFT-SALARY</t></is></c>
                <c r="D4"><v>50000</v></c>
                <c r="E4"><v>59550</v></c>
              </row>
            </sheetData>
          </worksheet>
        XML
      end
      io.string
    end
end
