# frozen_string_literal: true

require "ipaddr"

# Enforces an air-gapped network policy by default.
# Outbound TCP/HTTP connections to public internet hosts are blocked unless
# ALLOW_EXTERNAL_NETWORK=true is explicitly set. Loopback, Docker-internal
# single-label services (e.g. "ollama"), and private LAN/Tailscale addresses
# remain allowed so local AI and laptop/phone LAN setups work offline.
module AirGapPolicy
  class BlockedError < StandardError; end

  PRIVATE_RANGES = [
    IPAddr.new("127.0.0.0/8"),
    IPAddr.new("10.0.0.0/8"),
    IPAddr.new("172.16.0.0/12"),
    IPAddr.new("192.168.0.0/16"),
    IPAddr.new("100.64.0.0/10"), # Tailscale / CGNAT
    IPAddr.new("::1/128"),
    IPAddr.new("fc00::/7") # IPv6 Unique Local Addresses
  ].freeze

  module_function

  def external_network_allowed?(env: ENV)
    %w[true 1 yes].include?(env["ALLOW_EXTERNAL_NETWORK"].to_s.strip.downcase)
  end

  def allowed_host?(host, env: ENV)
    return true if external_network_allowed?(env: env)
    return false if host.blank?

    normalized = host.to_s.strip.downcase.delete_prefix("[").delete_suffix("]")
    return false if normalized.empty?

    return true if local_host?(normalized)

    extra_allowed_hosts(env: env).include?(normalized)
  end

  def local_host?(host)
    normalized = host.to_s.strip.downcase.delete_prefix("[").delete_suffix("]")
    return false if normalized.empty?

    return true if normalized == "localhost" || normalized.end_with?(".localhost", ".local")
    return true unless normalized.include?(".")

    ip = IPAddr.new(normalized)
    PRIVATE_RANGES.any? { |range| range.include?(ip) }
  rescue IPAddr::InvalidAddressError
    false
  end

  def assert_allowed!(host, env: ENV)
    return true if allowed_host?(host, env: env)

    raise BlockedError,
          "Blocked outbound connection to '#{host}' by air-gap policy (set ALLOW_EXTERNAL_NETWORK=true to allow external APIs)"
  end

  def extra_allowed_hosts(env: ENV)
    env_hosts = env["AIR_GAP_ALLOWED_HOSTS"].to_s.split(",").map { |h| h.strip.downcase }
    setting_hosts = begin
      defined?(Setting) ? Setting.ai_external_allowed_hosts.to_s.split(",").map { |h| h.strip.downcase } : []
    rescue StandardError
      []
    end
    scoped_hosts = Array(Thread.current[:air_gap_scoped_hosts]).map { |h| h.to_s.strip.downcase }

    (env_hosts + setting_hosts + scoped_hosts).reject(&:empty?).uniq
  end

  def with_allowed_hosts(hosts)
    previous = Thread.current[:air_gap_scoped_hosts]
    Thread.current[:air_gap_scoped_hosts] = Array(previous) + Array(hosts)
    yield
  ensure
    Thread.current[:air_gap_scoped_hosts] = previous
  end
end
