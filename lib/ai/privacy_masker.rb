# frozen_string_literal: true

require "uri"

module Ai
  # Reversible PII and financial identifier masker for LLM requests.
  # Strips account numbers, card last-4 digits, UPI VPAs, PAN/Aadhaar, emails,
  # phone numbers, explicit family/account names, and optionally exact amounts
  # before text reaches either local Ollama or external cloud LLM endpoints.
  class PrivacyMasker
    MODES = %w[always external_only off].freeze

    PAN_REGEX = /\b[A-Z]{5}[0-9]{4}[A-Z]\b/
    AADHAAR_REGEX = /\b\d{4}[\s-]\d{4}[\s-]\d{4}\b/
    IFSC_REGEX = /\b[A-Z]{4}0[A-Z0-9]{6}\b/
    EMAIL_REGEX = /\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b/
    VPA_REGEX = /\b[A-Za-z0-9._\-]{2,}@(?:okhdfcbank|okicici|oksbi|okaxis|ybl|ibl|axl|paytm|ptyes|upi|apl|icici|sbi|hdfcbank|axisbank|kotak|indus|idfcbank|barodampay)\b/i
    PHONE_REGEX = /(?<!\d)(?:\+91[\s\-]?)?[6-9]\d{9}(?!\d)/
    MASKED_LAST4_REGEX = /(?:a\/c|acct|account|card(?:\s+ending(?:\s+in)?)?|xx+|\*+)\s*[:\-]?\s*[*xX]{0,6}\d{4}\b/i
    LONG_ACCT_DIGITS_REGEX = /\b\d{9,18}\b/
    UPI_REF_REGEX = /\b(upi\s*(?:ref(?:\s*no)?|id)\s*[:#\-]?\s*)([A-Za-z0-9]{8,24})\b/i
    AMOUNT_REGEX = /(?:₹|INR|Rs\.?|\$|€|£)\s*[0-9][0-9,]*(?:\.[0-9]{1,2})?/i

    def self.mode
      configured = ENV["AI_PRIVACY_MASK_MODE"].presence || (defined?(Setting) ? Setting.ai_privacy_mask_mode.presence : nil)
      MODES.include?(configured) ? configured : "always"
    rescue StandardError
      "always"
    end

    def self.mask_amounts_enabled?
      return ENV["AI_PRIVACY_MASK_AMOUNTS"] == "true" if ENV["AI_PRIVACY_MASK_AMOUNTS"].present?

      defined?(Setting) ? ActiveModel::Type::Boolean.new.cast(Setting.ai_privacy_mask_amounts) : false
    rescue StandardError
      false
    end

    def self.for_endpoint(base_url, family: nil)
      external = !local_endpoint?(base_url)
      new(family: family, external: external)
    end

    def self.local_endpoint?(base_url)
      return false if base_url.blank?

      host = URI.parse(base_url.to_s).host
      AirGapPolicy.local_host?(host)
    rescue URI::InvalidURIError
      false
    end

    attr_reader :active

    def initialize(family: nil, external: true, mode: self.class.mode, mask_amounts: self.class.mask_amounts_enabled?)
      @family = family
      @external = external
      @mode = MODES.include?(mode.to_s) ? mode.to_s : "always"
      @mask_amounts = mask_amounts
      @active = (@mode == "always") || (@mode == "external_only" && @external)
      @forward = {}
      @reverse = {}
      @counters = Hash.new(0)
      @seeded_labels = []
      seed_family_entities! if @active && @family
    end

    def active?
      @active
    end

    def mask(text)
      return text unless @active && text.is_a?(String) && text.present?

      result = text.dup

      # 1. Exact family/user/account names (longest first so substrings don't shadow full names)
      @seeded_labels.each do |raw_label, token|
        result.gsub!(/\b#{Regexp.escape(raw_label)}\b/i, token)
      end

      # 2. Financial/PII regex patterns
      result.gsub!(UPI_REF_REGEX) { "#{Regexp.last_match(1)}[UPI_REF]" }
      result.gsub!(PAN_REGEX) { tokenize("PAN", Regexp.last_match(0), reversible: false) }
      result.gsub!(AADHAAR_REGEX) { tokenize("AADHAAR", Regexp.last_match(0), reversible: false) }
      result.gsub!(IFSC_REGEX) { tokenize("IFSC", Regexp.last_match(0), reversible: true) }
      result.gsub!(VPA_REGEX) { tokenize("UPI_VPA", Regexp.last_match(0), reversible: true) }
      result.gsub!(EMAIL_REGEX) { tokenize("EMAIL", Regexp.last_match(0), reversible: true) }
      result.gsub!(PHONE_REGEX) { tokenize("PHONE", Regexp.last_match(0), reversible: false) }
      result.gsub!(MASKED_LAST4_REGEX) { tokenize("ACCT", Regexp.last_match(0), reversible: true) }
      result.gsub!(LONG_ACCT_DIGITS_REGEX) { tokenize("ACCT_NUM", Regexp.last_match(0), reversible: false) }

      if @mask_amounts
        result.gsub!(AMOUNT_REGEX) { tokenize("AMT", Regexp.last_match(0), reversible: true) }
      end

      result
    end

    def mask_deep(obj)
      return obj unless @active

      case obj
      when String
        mask(obj)
      when Array
        obj.map { |v| mask_deep(v) }
      when Hash
        obj.transform_values { |v| mask_deep(v) }
      else
        obj
      end
    end

    def unmask(text)
      return text unless @active && text.is_a?(String) && text.present? && @reverse.any?

      result = text.dup
      @reverse.each do |token, original|
        result.gsub!(token, original)
      end
      result
    end

    def unmask_chat_response(response)
      return response unless @active && response.respond_to?(:messages)

      unmasked_messages = response.messages.map do |msg|
        if msg.respond_to?(:output_text) && msg.output_text.is_a?(String)
          Provider::LlmConcept::ChatMessage.new(
            id: msg.id,
            role: msg.role,
            output_text: unmask(msg.output_text)
          )
        else
          msg
        end
      end

      Provider::LlmConcept::ChatResponse.new(
        id: response.id,
        model: response.model,
        messages: unmasked_messages,
        function_requests: response.function_requests
      )
    end

    # Wraps a chunk callback so partial `[TOKEN_1]` tokens spanning adjacent
    # SSE chunks are buffered briefly and cleanly unmasked before UI streaming.
    def wrap_streamer(streamer)
      return streamer unless @active && streamer.respond_to?(:call)

      pending = +""
      lambda do |chunk|
        if chunk.respond_to?(:type) && chunk.type == "output_text" && chunk.data.is_a?(String)
          pending << chunk.data
          if (open_idx = pending.rindex("[")) && !pending[open_idx..].include?("]") && pending.length - open_idx <= 28
            emit_part = pending.slice!(0, open_idx)
            if emit_part.present?
              streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: unmask(emit_part), usage: chunk.usage))
            end
          else
            flushed = unmask(pending)
            pending.clear
            streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: flushed, usage: chunk.usage))
          end
        else
          if pending.present?
            streamer.call(Provider::LlmConcept::ChatStreamChunk.new(type: "output_text", data: unmask(pending), usage: nil))
            pending.clear
          end
          streamer.call(chunk)
        end
      end
    end

    private

      def seed_family_entities!
        labels = []
        if @family.respond_to?(:name) && @family.name.present? && @family.name.length >= 3
          labels << [ "FAMILY", @family.name, true ]
        end
        if @family.respond_to?(:users)
          @family.users.pluck(:first_name, :last_name, :email).each do |fn, ln, em|
            full = [ fn, ln ].compact.join(" ").strip
            labels << [ "USER", full, true ] if full.length >= 3
            labels << [ "USER", fn.to_s.strip, true ] if fn.to_s.strip.length >= 3
            labels << [ "EMAIL", em.to_s.strip, true ] if em.present?
          end
        end
        if @family.respond_to?(:accounts)
          @family.accounts.pluck(:name).each do |acc_name|
            labels << [ "ACCT_NAME", acc_name.to_s.strip, true ] if acc_name.to_s.strip.length >= 3
          end
        end

        @seeded_labels = labels
          .uniq { |_, raw, _| raw.downcase }
          .sort_by { |_, raw, _| -raw.length }
          .map { |kind, raw, rev| [ raw, tokenize(kind, raw, reversible: rev) ] }
      rescue StandardError
        @seeded_labels = []
      end

      def tokenize(kind, raw, reversible:)
        key = "#{kind}:#{raw.downcase}"
        return @forward[key] if @forward.key?(key)

        @counters[kind] += 1
        token = "[#{kind}_#{@counters[kind]}]"
        @forward[key] = token
        @reverse[token] = raw if reversible
        token
      end
  end
end
