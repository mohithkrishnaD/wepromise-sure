# frozen_string_literal: true

# Configuration-only checks for optional operator integrations. This class never
# initializes a client, sends a test event, or changes telemetry consent.
class ConfigurationHealth::OptionalServices
  Service = Data.define(:key, :status, :settings, :notes) do
    def tone
      status == :incomplete ? :warning : :neutral
    end
  end

  LANGFUSE_KEYS = %w[LANGFUSE_PUBLIC_KEY LANGFUSE_SECRET_KEY].freeze
  STRIPE_KEYS = %w[STRIPE_SECRET_KEY STRIPE_WEBHOOK_SECRET].freeze
  STRIPE_PRICES = %w[STRIPE_MONTHLY_PRICE_ID STRIPE_ANNUAL_PRICE_ID].freeze
  LOGTAIL_KEYS = %w[LOGTAIL_API_KEY LOGTAIL_INGESTING_HOST].freeze

  # Returns only static identifiers and status metadata, never setting values.
  def checks
    [ langfuse, sentry, skylight, stripe, posthog, logtail ]
  end

  def langfuse
    service(:langfuse, :disabled)
  end

  def sentry
    service(:sentry, :disabled)
  end

  def skylight
    service(:skylight, :disabled, notes: [ :explicitly_disabled ])
  end

  def stripe
    # Self-hosted subscription checkout is disabled, but webhook processing can
    # still use Stripe. Price IDs are required only for the managed checkout UI.
    self_hosted = Rails.application.config.app_mode.self_hosted?
    required = self_hosted ? STRIPE_KEYS : STRIPE_KEYS + STRIPE_PRICES
    notes = self_hosted ? [ :self_hosted_checkout_disabled ] : []
    environment_service(:stripe, required, intended: STRIPE_PRICES.any? { |key| ENV[key].present? }, notes: notes)
  end

  def posthog
    service(:posthog, :disabled, notes: [ :browser_analytics_disabled, :shared_feedback_disabled ])
  end

  def logtail
    service(:logtail, :disabled)
  end

  private
    def service(key, status, settings: [], notes: [])
      Service.new(key: key, status: status, settings: settings, notes: notes)
    end

    def environment_service(key, required, intended: false, notes: [])
      missing = required.select { |name| ENV[name].blank? }
      status = if missing.empty?
        :configured
      elsif missing.length == required.length && !intended
        :not_configured
      else
        :incomplete
      end
      service(key, status, settings: status == :incomplete ? missing : [], notes: notes)
    end
end
