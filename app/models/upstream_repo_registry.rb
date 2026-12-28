# frozen_string_literal: true

require "json"
require "securerandom"

# Persistent local registry of customized open-source repositories stored cleanly
# inside Setting.upstream_repos_json, pre-populated on first access with editable defaults.
class UpstreamRepoRegistry
  STARTER_REPOS = [
    { "name" => "Sure Finance (Customized)", "repo" => "we-promise/sure", "installed_version" => "b9713e538", "notes" => "Telemetry stripped, AirGapPolicy, PDF/XLS/XLSX import, batch entry, Wi-Fi APK updater" },
    { "name" => "PocketPal AI", "repo" => "a-ghorbani/pocketpal-ai", "installed_version" => "main", "notes" => "Mobile offline LLM (customized)" },
    { "name" => "BookOrbit", "repo" => "bookorbit/bookorbit", "installed_version" => "main", "notes" => "PDF & Book Library" },
    { "name" => "Open Notebook", "repo" => "lfnovo/open-notebook", "installed_version" => "main", "notes" => "Local NotebookLM" },
    { "name" => "GymMane", "repo" => "InlitX/GymMane", "installed_version" => "main", "notes" => "Offline Gym Tracker" },
    { "name" => "Stirling-PDF", "repo" => "Stirling-Tools/Stirling-PDF", "installed_version" => "main", "notes" => "Self-hosted PDF Tools" },
    { "name" => "MinerU", "repo" => "opendatalab/MinerU", "installed_version" => "main", "notes" => "PDF to Markdown extractor" },
    { "name" => "BloomeeTunes", "repo" => "Ankeshkumawat/BloomeeTunes", "installed_version" => "main", "notes" => "Music app" },
    { "name" => "Rough.js", "repo" => "rough-stuff/rough", "installed_version" => "v4.6.6", "notes" => "Core sketching library" },
    { "name" => "KaTeX", "repo" => "KaTeX/KaTeX", "installed_version" => "v0.16.11", "notes" => "Math renderer" },
    { "name" => "PDF.js", "repo" => "mozilla/pdf.js", "installed_version" => "v4.0.379", "notes" => "Core PDF viewer" }
  ].freeze

  def self.all
    raw = Setting.upstream_repos_json.presence
    if raw.blank?
      seeded = STARTER_REPOS.map do |item|
        item.merge(
          "id" => SecureRandom.uuid,
          "last_checked" => nil,
          "latest_version" => nil,
          "status" => "unchecked",
          "behind_summary" => nil,
          "releases" => [],
          "commits" => [],
          "changed_files" => [],
          "flagged_keywords" => [],
          "ai_report" => nil
        )
      end
      save_all!(seeded)
      return seeded
    end

    parsed = JSON.parse(raw)
    parsed.is_a?(Array) ? parsed : []
  rescue JSON::ParserError
    []
  end

  def self.save_all!(list)
    Setting.upstream_repos_json = JSON.generate(list)
    list
  end

  def self.find(id)
    all.find { |r| r["id"] == id.to_s }
  end

  def self.add!(name:, repo:, installed_version:, notes: nil)
    list = all
    entry = {
      "id" => SecureRandom.uuid,
      "name" => name.to_s.strip,
      "repo" => repo.to_s.strip,
      "installed_version" => installed_version.to_s.strip.presence || "main",
      "notes" => notes.to_s.strip,
      "last_checked" => nil,
      "latest_version" => nil,
      "status" => "unchecked",
      "behind_summary" => nil,
      "releases" => [],
      "commits" => [],
      "changed_files" => [],
      "flagged_keywords" => [],
      "ai_report" => nil
    }
    list << entry
    save_all!(list)
    entry
  end

  def self.update!(id, attrs)
    list = all
    entry = list.find { |r| r["id"] == id.to_s }
    return nil unless entry

    attrs.each { |k, v| entry[k.to_s] = v }
    save_all!(list)
    entry
  end

  def self.delete!(id)
    list = all.reject { |r| r["id"] == id.to_s }
    save_all!(list)
  end

  def self.import_json!(json_str)
    parsed = JSON.parse(json_str.to_s)
    raise ArgumentError, "JSON must be an array of tracked repository objects." unless parsed.is_a?(Array)

    normalized = parsed.filter_map do |item|
      next unless item.is_a?(Hash) && item["repo"].present?

      {
        "id" => item["id"].presence || SecureRandom.uuid,
        "name" => item["name"].presence || item["repo"],
        "repo" => item["repo"].to_s.strip,
        "installed_version" => item["installed_version"].to_s.strip.presence || "main",
        "notes" => item["notes"].to_s,
        "last_checked" => item["last_checked"],
        "latest_version" => item["latest_version"],
        "status" => item["status"] || "unchecked",
        "behind_summary" => item["behind_summary"],
        "releases" => Array(item["releases"]),
        "commits" => Array(item["commits"]),
        "changed_files" => Array(item["changed_files"]),
        "flagged_keywords" => Array(item["flagged_keywords"]),
        "ai_report" => item["ai_report"]
      }
    end
    save_all!(normalized)
    normalized.size
  end
end
