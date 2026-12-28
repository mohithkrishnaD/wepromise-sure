# frozen_string_literal: true

module LocalOps
  # Generates a human-readable, future-proof plain-text hledger journal snapshot
  # that remains readable decades from now without Docker or Sure.
  class LedgerExport
    def self.to_hledger(entries)
      lines = [ "; Sure Finance Local Plain-Text Ledger Export (#{Time.now.utc.strftime('%Y-%m-%d')})", "" ]

      Array(entries).each do |e|
        date = e.respond_to?(:date) ? e.date : (e[:date] || e["date"])
        name = (e.respond_to?(:name) ? e.name : (e[:name] || e["name"])).to_s.strip
        amount = (e.respond_to?(:amount) ? e.amount : (e[:amount] || e["amount"])).to_f
        currency = (e.respond_to?(:currency) ? e.currency : (e[:currency] || e["currency"] || "INR")).to_s
        account = (e.respond_to?(:account) && e.account ? e.account.name : (e[:account] || e["account"] || "Bank")).to_s
        category = (e.respond_to?(:category) && e.category ? e.category.name : (e[:category] || e["category"] || "Uncategorized")).to_s

        lines << "#{date} #{name.empty? ? 'Transaction' : name}"
        if amount.negative?
          abs_amt = format("%.2f", amount.abs)
          lines << "    Expenses:#{sanitize(category)}  #{currency} #{abs_amt}"
          lines << "    Assets:#{sanitize(account)}"
        else
          abs_amt = format("%.2f", amount)
          lines << "    Assets:#{sanitize(account)}  #{currency} #{abs_amt}"
          lines << "    Income:#{sanitize(category)}"
        end
        lines << ""
      end

      lines.join("\n")
    end

    def self.sanitize(label)
      label.to_s.gsub(/\s+/, " ").strip.gsub(":", " -")
    end
  end
end
