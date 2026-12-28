class SecurityHealthCheckJob < ApplicationJob
  queue_as :scheduled

  def perform
    return if Rails.env.development?
    return unless AirGapPolicy.external_network_allowed?

    Security::HealthChecker.check_all
  end
end
