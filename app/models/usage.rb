# Telemetry capture is disabled in this air-gapped local build.
class Usage
  EVENTS = %w[web_ui_served_daily ai_assistant_served_daily job_served_daily mcp_call_served_daily].freeze

  def self.enabled?(_event)
    false
  end

  def self.capture(_event, user: nil, date: nil, ip: nil)
    nil
  end
end
