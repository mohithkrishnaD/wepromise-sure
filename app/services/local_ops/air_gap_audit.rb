# frozen_string_literal: true

require "json"

module LocalOps
  # Read-only privacy and security self-check dashboard state.
  class AirGapAudit
    def self.status
      allow_external = ENV["ALLOW_EXTERNAL_NETWORK"] == "true"
      allowed_hosts = ENV["AIR_GAP_ALLOWED_HOSTS"].to_s.split(",").map(&:strip).reject(&:empty?)
      db_hosts = (Setting.ai_external_allowed_hosts.to_s.split(",").map(&:strip).reject(&:empty?) rescue [])
      mask_mode = (Setting.ai_privacy_mask_mode rescue ENV.fetch("AI_PRIVACY_MASK_MODE", "always"))
      last_backup = (Setting.last_local_backup_at rescue nil)

      meta_path = Rails.root.join("public", "apk", "release.json")
      apk_meta = if File.file?(meta_path)
                   JSON.parse(File.read(meta_path, encoding: "bom|utf-8")) rescue {}
                 else
                   {}
                 end

      {
        air_gap_enforced: !allow_external,
        allowed_hosts: (allowed_hosts + db_hosts).uniq,
        ai_privacy_mask_mode: mask_mode.presence || "always",
        encryption_configured: ENV["ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"].present?,
        last_backup_at: last_backup,
        apk_version: apk_meta["version"],
        apk_build_number: apk_meta["build_number"],
        apk_sha256: apk_meta["sha256"]
      }
    end
  end
end
