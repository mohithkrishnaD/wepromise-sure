# frozen_string_literal: true

require "net/http"
require_relative "../../lib/air_gap_policy"

# Blocks all outbound Net::HTTP connections to external internet hosts unless
# ALLOW_EXTERNAL_NETWORK=true is set. Localhost, Docker service names, and
# private LAN/Tailscale hosts are permitted so local AI works air-gapped.
module NetHttpAirGapGuard
  def connect
    AirGapPolicy.assert_allowed!(address) unless Rails.env.test?
    super
  end
end

Net::HTTP.prepend(NetHttpAirGapGuard) unless Net::HTTP < NetHttpAirGapGuard
