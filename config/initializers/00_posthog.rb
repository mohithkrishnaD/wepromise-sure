# PostHog telemetry and self-hosted feedback are permanently disabled in this
# air-gapped local build. Keep the configuration stub so callers/health checks
# evaluate cleanly without loading the PostHog client or hardcoding keys.
Rails.configuration.x.posthog = ActiveSupport::OrderedOptions.new
Rails.configuration.x.posthog.development_enabled = false
Rails.configuration.x.posthog.api_key = nil
Rails.configuration.x.posthog.host = nil
Rails.configuration.x.posthog.feedback_enabled = false
Rails.configuration.x.posthog.self_hosted_feedback_project = {}.freeze
Rails.configuration.x.posthog.feedback_surveys = {}.freeze

def (Rails.configuration.x.posthog).browser_enabled?
  false
end

Rails.configuration.x.posthog.define_singleton_method(:enabled) do
  false
end
