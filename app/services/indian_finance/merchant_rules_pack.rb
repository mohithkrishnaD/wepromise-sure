# frozen_string_literal: true

module IndianFinance
  # Idempotent starter pack of editable Indian UPI / merchant auto-tagging rules
  # built directly on Sure's native Rule / Rule::Condition / Rule::Action models.
  class MerchantRulesPack
    STARTER_RULES = [
      { name: "India: Swiggy Delivery", match: "SWIGGY", tag: "Food-Delivery" },
      { name: "India: Zomato Delivery", match: "ZOMATO", tag: "Food-Delivery" },
      { name: "India: Zepto Groceries", match: "ZEPTO", tag: "Groceries" },
      { name: "India: Blinkit Groceries", match: "BLINKIT", tag: "Groceries" },
      { name: "India: IRCTC Rail", match: "IRCTC", tag: "Travel" },
      { name: "India: FASTag Toll", match: "FASTAG", tag: "Commute" },
      { name: "India: Amazon Shopping", match: "AMAZON", tag: "Shopping" },
      { name: "India: Flipkart Shopping", match: "FLIPKART", tag: "Shopping" },
      { name: "India: CRED Card Payment", match: "CRED", tag: "Card-Payment" },
      { name: "India: Razorpay Gateway", match: "RAZORPAY", tag: "UPI-Gateway" },
      { name: "India: BharatPe QR", match: "BHARATPE", tag: "UPI-Merchant" },
      { name: "India: PhonePe UPI (@ybl)", match: "@ybl", tag: "UPI-PhonePe" },
      { name: "India: GPay HDFC (@okhdfcbank)", match: "@okhdfcbank", tag: "UPI-GPay" },
      { name: "India: Paytm UPI (@paytm)", match: "@paytm", tag: "UPI-Paytm" }
    ].freeze

    def self.seed_for!(family)
      created = 0
      skipped = 0

      STARTER_RULES.each do |spec|
        if family.rules.exists?(name: spec[:name])
          skipped += 1
          next
        end

        rule = family.rules.new(
          name: spec[:name],
          resource_type: "transaction",
          active: true,
          apply_immediately: false
        )
        rule.conditions.build(
          condition_type: "transaction_name",
          operator: "like",
          value: spec[:match]
        )
        rule.actions.build(
          action_type: "set_transaction_tags",
          value: spec[:tag]
        )

        if rule.save
          created += 1
        else
          skipped += 1
        end
      end

      { created: created, skipped: skipped, total: STARTER_RULES.size }
    end
  end
end
