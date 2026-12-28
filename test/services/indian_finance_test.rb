# frozen_string_literal: true

require "test_helper"

class IndianFinanceTest < ActiveSupport::TestCase
  test "NumberFormatter formats Indian and international grouping" do
    assert_equal "₹950.00", IndianFinance::NumberFormatter.format_inr(950)
    assert_equal "₹1,23,456.78", IndianFinance::NumberFormatter.format_inr(123_456.78)
    assert_equal "₹1,23,45,678.50", IndianFinance::NumberFormatter.format_inr(12_345_678.5)
    assert_equal "-₹45,200.00", IndianFinance::NumberFormatter.format_inr(-45_200)
    assert_equal "₹12,345,678.50", IndianFinance::NumberFormatter.format_inr(12_345_678.5, indian_grouping: false)
  end

  test "Period supports Indian financial year presets" do
    assert Period.valid_key?("current_fy")
    assert Period.valid_key?("last_fy")
    cur = Period.from_key("current_fy")
    last = Period.from_key("last_fy")
    assert_equal 4, cur.start_date.month
    assert_equal 1, cur.start_date.day
    assert_equal 4, last.start_date.month
    assert_equal 3, last.end_date.month
    assert_equal 31, last.end_date.day
  end

  test "CreditCardTools calculates No-Cost EMI and interest-bearing EMI" do
    no_cost = IndianFinance::CreditCardTools.emi_schedule(
      principal: 60_000,
      annual_rate_percent: 0,
      tenure_months: 6,
      processing_fee: 199,
      start_date: Date.new(2026, 12, 25)
    )
    assert_equal 10_000.0, no_cost.monthly_emi
    assert_equal 0.0, no_cost.total_interest
    assert_equal 6, no_cost.installments.size
    assert_in_delta 35.82, no_cost.total_gst, 0.01

    paid = IndianFinance::CreditCardTools.emi_schedule(
      principal: 60_000,
      annual_rate_percent: 15,
      tenure_months: 6,
      start_date: Date.new(2026, 12, 25)
    )
    assert paid.total_interest.positive?
    assert_equal 6, paid.installments.size
    assert_in_delta 60_000.0, paid.installments.sum(&:principal), 0.1
  end

  test "CreditCardTools estimates cashback from custom and default rates" do
    txs = [
      { name: "SWIGGY ORDER", amount: -1000 },
      { name: "LOCAL BAKERY", amount: -500 }
    ]
    res = IndianFinance::CreditCardTools.estimate_cashback(transactions: txs)
    assert_equal 1500.0, res[:total_spend]
    assert_equal 55.0, res[:estimated_cashback]
  end

  test "SinkingFunds enriches remaining amount and monthly contribution" do
    enriched = IndianFinance::SinkingFunds.enrich(
      { "id" => "1", "name" => "Insurance", "target_amount" => 18_000, "saved_amount" => 6_000, "due_date" => "2027-06-25" },
      as_of: Date.new(2026, 12, 25)
    )
    assert_equal 12_000.0, enriched["remaining_amount"]
    assert_in_delta 33.3, enriched["progress_percent"], 0.1
    assert enriched["monthly_needed"].positive?
  end
end
