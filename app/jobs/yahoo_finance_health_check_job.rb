class YahooFinanceHealthCheckJob < ApplicationJob
  def perform
    return unless AirGapPolicy.external_network_allowed?

    Provider::YahooFinance.new.refresh_health_status
  end
end
