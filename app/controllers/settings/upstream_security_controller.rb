# frozen_string_literal: true

module Settings
  class UpstreamSecurityController < ApplicationController
    layout "settings"

    before_action :ensure_admin!

    def show
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ "Upstream & Security", nil ]
      ]
      @repos = UpstreamRepoRegistry.all
      @air_gap_strict = !AirGapPolicy.allowed_host?("api.github.com")
      @github_token_present = Setting.github_read_token.present?
      @pending_confirm_repo_id = params[:confirm_repo_id]
      @pending_confirm_all = params[:confirm_all] == "1"
    end

    def add_repo
      name = params[:name].to_s.strip
      repo = params[:repo].to_s.strip
      if name.blank? || repo.blank?
        return redirect_to settings_upstream_security_path, alert: "Provide both display name and owner/repo slug."
      end

      UpstreamRepoRegistry.add!(
        name: name,
        repo: repo,
        installed_version: params[:installed_version],
        notes: params[:notes]
      )
      redirect_to settings_upstream_security_path, notice: "Added #{repo} to Upstream & Security tracker."
    end

    def update_repo
      updated = UpstreamRepoRegistry.update!(
        params[:id],
        "name" => params[:name].to_s.strip,
        "repo" => params[:repo].to_s.strip,
        "installed_version" => params[:installed_version].to_s.strip,
        "notes" => params[:notes].to_s.strip
      )
      if updated
        redirect_to settings_upstream_security_path, notice: "Updated #{updated['repo']}."
      else
        redirect_to settings_upstream_security_path, alert: "Repository entry not found."
      end
    end

    def delete_repo
      UpstreamRepoRegistry.delete!(params[:id])
      redirect_to settings_upstream_security_path, notice: "Removed repository from tracker."
    end

    def check_update
      if strict_confirmation_needed?
        return redirect_to settings_upstream_security_path(confirm_repo_id: params[:id])
      end

      entry = UpstreamRepoRegistry.find(params[:id])
      return redirect_to settings_upstream_security_path, alert: "Repository not found." unless entry

      result = github_client.check_repo(
        repo_slug: entry["repo"],
        installed_version: entry["installed_version"]
      )
      UpstreamRepoRegistry.update!(entry["id"], result)
      redirect_to settings_upstream_security_path, notice: "Checked #{entry['repo']}: #{result['behind_summary']}."
    rescue UpstreamTracker::GithubClient::ApiError => e
      redirect_to settings_upstream_security_path, alert: e.message
    end

    def check_all
      if strict_confirmation_needed?
        return redirect_to settings_upstream_security_path(confirm_all: "1")
      end

      client = github_client
      checked = 0
      errors = []

      UpstreamRepoRegistry.all.each do |entry|
        result = client.check_repo(
          repo_slug: entry["repo"],
          installed_version: entry["installed_version"]
        )
        UpstreamRepoRegistry.update!(entry["id"], result)
        checked += 1
      rescue UpstreamTracker::GithubClient::ApiError => e
        errors << "#{entry['repo']}: #{e.message}"
      end

      if errors.any?
        redirect_to settings_upstream_security_path, alert: "Checked #{checked} repo(s); issues: #{errors.first(2).join(' | ')}"
      else
        redirect_to settings_upstream_security_path, notice: "Checked #{checked} tracked repositories cleanly."
      end
    end

    def mark_updated
      entry = UpstreamRepoRegistry.find(params[:id])
      return redirect_to settings_upstream_security_path, alert: "Repository not found." unless entry

      target = entry["latest_version"].presence || entry["installed_version"]
      UpstreamRepoRegistry.update!(
        entry["id"],
        "installed_version" => target,
        "status" => "up_to_date",
        "behind_summary" => "Up to date",
        "releases" => [],
        "commits" => [],
        "changed_files" => [],
        "flagged_keywords" => []
      )
      redirect_to settings_upstream_security_path, notice: "Marked #{entry['repo']} as updated to #{target}."
    end

    def analyze_ai
      entry = UpstreamRepoRegistry.find(params[:id])
      return redirect_to settings_upstream_security_path, alert: "Repository not found." unless entry

      report = github_client.analyze_with_ai(repo_entry: entry, family: Current.family)
      UpstreamRepoRegistry.update!(entry["id"], "ai_report" => report)
      redirect_to settings_upstream_security_path, notice: "AI audit completed for #{entry['repo']}."
    rescue UpstreamTracker::GithubClient::ApiError, StandardError => e
      redirect_to settings_upstream_security_path, alert: e.message
    end

    def save_token
      raw = params[:github_read_token].to_s.strip
      Setting.github_read_token = raw.presence
      redirect_to settings_upstream_security_path, notice: raw.present? ? "Saved read-only GitHub PAT." : "Cleared GitHub PAT."
    end

    def export
      send_data(
        JSON.pretty_generate(UpstreamRepoRegistry.all),
        filename: "sure-upstream-repos-#{Date.current}.json",
        type: "application/json",
        disposition: "attachment"
      )
    end

    def import_json
      file = params[:file]
      content = file.respond_to?(:read) ? file.read : params[:json_text].to_s
      count = UpstreamRepoRegistry.import_json!(content)
      redirect_to settings_upstream_security_path, notice: "Imported #{count} tracked repositories."
    rescue JSON::ParserError, ArgumentError => e
      redirect_to settings_upstream_security_path, alert: "Invalid JSON: #{e.message}"
    end

    private

      def ensure_admin!
        redirect_to root_path, alert: t("accounts.not_authorized") unless Current.user&.admin?
      end

      def strict_confirmation_needed?
        !AirGapPolicy.allowed_host?("api.github.com") && params[:confirm_external_check] != "1"
      end

      def github_client
        UpstreamTracker::GithubClient.new(token: Setting.github_read_token)
      end
  end
end
