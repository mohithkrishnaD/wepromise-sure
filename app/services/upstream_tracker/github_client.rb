# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module UpstreamTracker
  # Strictly on-demand reader for GitHub public repository releases, commits,
  # and compare diffs. Never called on boot or in background jobs; every request
  # goes through AirGapPolicy.with_allowed_hosts(["api.github.com"]) after
  # explicit user confirmation.
  class GithubClient
    class ApiError < StandardError; end

    API_ORIGIN = "https://api.github.com"

    SECURITY_KEYWORDS = %w[
      cve security vulnerability xss sqli injection auth csrf rce
      telemetry analytics posthog sentry logtail skylight langfuse
      postinstall preinstall androidmanifest.xml package.json gemfile dockerfile
    ].freeze

    def initialize(token: nil)
      @token = token.to_s.strip.presence
    end

    def check_repo(repo_slug:, installed_version:)
      owner, name = parse_slug!(repo_slug)
      releases = fetch_releases(owner, name)

      latest_version = nil
      new_releases = []
      commits = []
      changed_files = []
      behind_summary = "Up to date"
      status = "up_to_date"

      if releases.any?
        latest_version = releases.first["tag_name"].to_s
        new_releases = releases_since(releases, installed_version)
      end

      if installed_version.present?
        target_ref = latest_version.presence || default_branch(owner, name)
        compare = fetch_compare(owner, name, installed_version, target_ref) if target_ref.present?
        if compare && compare["commits"].is_a?(Array)
          latest_version ||= target_ref
          commits = compare["commits"].first(30).map do |c|
            {
              "sha" => c["sha"].to_s[0, 7],
              "message" => c.dig("commit", "message").to_s.lines.first.to_s.strip,
              "date" => c.dig("commit", "author", "date").to_s[0, 10]
            }
          end
          changed_files = Array(compare["files"]).first(80).map { |f| f["filename"].to_s }
          ahead_by = compare["ahead_by"].to_i
          if ahead_by.positive? || new_releases.any?
            status = "behind"
            parts = []
            parts << "#{new_releases.size} release(s)" if new_releases.any?
            parts << "#{ahead_by} commit(s)" if ahead_by.positive?
            behind_summary = "#{parts.join(' / ')} behind"
          end
        end
      end

      # Fallback to recent commits on default branch when releases/compare yielded nothing
      if commits.empty? && new_releases.empty?
        branch = default_branch(owner, name)
        recent = fetch_commits(owner, name, branch)
        latest_version ||= recent.first&.dig("sha").to_s[0, 7].presence || branch
        commits = recent.first(15).map do |c|
          {
            "sha" => c["sha"].to_s[0, 7],
            "message" => c.dig("commit", "message").to_s.lines.first.to_s.strip,
            "date" => c.dig("commit", "author", "date").to_s[0, 10]
          }
        end
        if installed_version.present? && latest_version.present? &&
           !versions_match?(installed_version, latest_version)
          status = "behind"
          behind_summary = new_releases.any? ? "#{new_releases.size} release(s) behind" : "#{commits.size} recent commit(s)"
        end
      end

      formatted_releases = new_releases.map do |r|
        {
          "tag" => r["tag_name"].to_s,
          "name" => r["name"].to_s.presence || r["tag_name"].to_s,
          "published_at" => r["published_at"].to_s[0, 10],
          "body" => r["body"].to_s[0, 4000]
        }
      end

      flags = detect_security_flags(
        releases: formatted_releases,
        commits: commits,
        changed_files: changed_files
      )

      {
        "latest_version" => latest_version,
        "status" => status,
        "behind_summary" => behind_summary,
        "last_checked" => Time.current.utc.iso8601,
        "releases" => formatted_releases,
        "commits" => commits,
        "changed_files" => changed_files,
        "flagged_keywords" => flags
      }
    end

    def analyze_with_ai(repo_entry:, family:)
      releases_text = Array(repo_entry["releases"]).map { |r| "[#{r['tag']} #{r['published_at']}] #{r['body'].to_s[0, 800]}" }.join("\n\n")
      commits_text = Array(repo_entry["commits"]).first(25).map { |c| "- #{c['sha']}: #{c['message']}" }.join("\n")
      files_text = Array(repo_entry["changed_files"]).first(50).join(", ")
      flags_text = Array(repo_entry["flagged_keywords"]).join(", ")

      prompt = <<~PROMPT
        You are auditing upstream changes for a customized local/air-gapped repository.
        Repository: #{repo_entry['repo']}
        Installed base: #{repo_entry['installed_version']}
        Latest upstream: #{repo_entry['latest_version']}
        My local customizations to preserve: #{repo_entry['notes']}
        Detected keyword flags: #{flags_text.presence || 'none'}

        Releases:
        #{releases_text.presence || '(none)'}

        Recent commits:
        #{commits_text.presence || '(none)'}

        Changed files sample:
        #{files_text.presence || '(unavailable)'}

        Return a concise, practical markdown report with exact 3 headings:
        1. Security & critical bug fixes to prioritize
        2. Useful new features worth merging
        3. Privacy/telemetry risk flags to inspect before rebasing
      PROMPT

      run_llm_prompt(prompt, family: family)
    end

    def detect_security_flags(releases:, commits:, changed_files:)
      haystack = [
        releases.map { |r| "#{r['tag']} #{r['name']} #{r['body']}" },
        commits.map { |c| c["message"] },
        changed_files
      ].flatten.join("\n").downcase

      SECURITY_KEYWORDS.select { |kw| haystack.include?(kw.downcase) }.uniq
    end

    private

      def parse_slug!(slug)
        parts = slug.to_s.strip.split("/")
        raise ApiError, "Repository must be formatted as owner/repo (got '#{slug}')" unless parts.size == 2 && parts.all?(&:present?)

        parts
      end

      def fetch_releases(owner, name)
        data = get_json("/repos/#{owner}/#{name}/releases?per_page=15")
        data.is_a?(Array) ? data : []
      rescue ApiError
        []
      end

      def default_branch(owner, name)
        data = get_json("/repos/#{owner}/#{name}")
        data.is_a?(Hash) ? data["default_branch"].presence || "main" : "main"
      rescue ApiError
        "main"
      end

      def fetch_compare(owner, name, base_ref, head_ref)
        b = URI.encode_www_form_component(base_ref.to_s.strip)
        h = URI.encode_www_form_component(head_ref.to_s.strip)
        get_json("/repos/#{owner}/#{name}/compare/#{b}...#{h}")
      rescue ApiError
        nil
      end

      def fetch_commits(owner, name, branch)
        b = URI.encode_www_form_component(branch.to_s)
        data = get_json("/repos/#{owner}/#{name}/commits?sha=#{b}&per_page=20")
        data.is_a?(Array) ? data : []
      rescue ApiError
        []
      end

      def releases_since(releases, installed_version)
        return releases.first(10) if installed_version.blank?

        idx = releases.index { |r| versions_match?(r["tag_name"], installed_version) }
        idx ? releases[0...idx] : releases.first(10)
      end

      def versions_match?(a, b)
        na = a.to_s.strip.downcase.delete_prefix("v")
        nb = b.to_s.strip.downcase.delete_prefix("v")
        na == nb || a.to_s.strip.downcase.start_with?(b.to_s.strip.downcase) || b.to_s.strip.downcase.start_with?(a.to_s.strip.downcase)
      end

      def get_json(path)
        uri = URI.parse("#{API_ORIGIN}#{path}")
        AirGapPolicy.with_allowed_hosts([ "api.github.com" ]) do
          http = Net::HTTP.new(uri.host, uri.port)
          http.use_ssl = true
          http.open_timeout = 10
          http.read_timeout = 20

          req = Net::HTTP::Get.new(uri.request_uri)
          req["Accept"] = "application/vnd.github+json"
          req["User-Agent"] = "SureFinance-Local-UpstreamTracker"
          req["X-GitHub-Api-Version"] = "2022-11-28"
          req["Authorization"] = "Bearer #{@token}" if @token.present?

          res = http.request(req)
          case res.code.to_i
          when 200..299
            JSON.parse(res.body)
          when 403, 429
            raise ApiError, "GitHub API rate limit reached (#{res.code}). Add an optional read-only GitHub PAT above to increase quota."
          when 404
            raise ApiError, "Repository or ref not found on GitHub (#{path})."
          else
            raise ApiError, "GitHub API returned HTTP #{res.code}."
          end
        end
      end

      def run_llm_prompt(prompt, family:)
        config = Ai::Config.current
        model = config.routes_for(:chat).first&.model || config.models.first
        raise ApiError, "No AI model is configured yet. Add Local Ollama or an API key in Settings -> Self-Hosting first." unless model

        endpoint = model.endpoint
        if endpoint.protocol == :anthropic
          provider = Provider::Anthropic.new(endpoint.api_key, base_url: endpoint.base_url, model: model.name)
          resp = provider.chat_response(prompt, model: model.name, instructions: "Be concise and factual.", family: family)
          resp.messages.map(&:output_text).join("\n").strip
        else
          provider = Provider::Openai.new(endpoint.api_key, uri_base: endpoint.base_url, model: model.name, extra_headers: endpoint.extra_headers)
          resp = provider.chat_response(prompt, model: model.name, instructions: "Be concise and factual.", family: family)
          resp.messages.map(&:output_text).join("\n").strip
        end
      end
  end
end
