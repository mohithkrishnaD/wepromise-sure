# frozen_string_literal: true

require "test_helper"

class Import::PdfTextStatementParserTest < ActiveSupport::TestCase
  test "parses indian bank layout lines using balance delta and cr/dr markers" do
    sample_text = <<~TEXT
      Date         Narration                        Withdrawal    Deposit    Balance
      10/12/2026   OPENING BALANCE                                         10,000.00
      11/12/2026   UPI/DR/SWIGGY FOOD                   450.00              9,550.00
      12/12/2026   NEFT SALARY                                   50,000.00 59,550.00
      13/12/2026   AMAZON PAY INDIA                  1,299.00 Dr           58,251.00
    TEXT

    parser = Import::PdfTextStatementParser.new("%PDF-1.4\n")
    rows = parser.send(:parse_transactions, sample_text)

    assert_equal 3, rows.length
    assert_equal({ date: "11/12/2026", description: "UPI/DR/SWIGGY FOOD", amount: -450.0 }, rows[0])
    assert_equal({ date: "12/12/2026", description: "NEFT SALARY", amount: 50_000.0 }, rows[1])
    assert_equal({ date: "13/12/2026", description: "AMAZON PAY INDIA", amount: -1299.0 }, rows[2])
  end
end
