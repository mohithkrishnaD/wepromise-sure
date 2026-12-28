# frozen_string_literal: true

require "digest/sha2"

# Serves the local Android APK and release metadata over home Wi-Fi / LAN
# without needing any third-party file-sharing service (e.g., sharedrop.io).
class MobileReleasesController < ApplicationController
  skip_authentication
  skip_forgery_protection

  APK_DIR = Rails.root.join("public", "apk").freeze
  APK_PATH = APK_DIR.join("sure-mobile.apk").freeze
  META_PATH = APK_DIR.join("release.json").freeze

  before_action :ensure_local_network!

  def latest
    unless File.file?(APK_PATH) && File.size?(APK_PATH)
      return render json: { available: false, message: "No APK built yet. Run build-mobile-apk.bat on your laptop." }
    end

    meta = read_metadata
    size_bytes = File.size(APK_PATH)
    sha256 = meta["sha256"].presence || Digest::SHA256.file(APK_PATH).hexdigest

    render json: {
      available: true,
      version: meta["version"] || "1.2.0",
      build_number: meta["build_number"].to_i,
      build_mode: meta["build_mode"] || "release",
      filename: "sure-mobile.apk",
      size_bytes: size_bytes,
      sha256: sha256,
      built_at: meta["built_at"] || File.mtime(APK_PATH).utc.iso8601,
      download_path: "/mobile/sure-mobile.apk"
    }
  end

  def apk
    unless File.file?(APK_PATH) && File.size?(APK_PATH)
      return render plain: "No APK found. Run build-mobile-apk.bat on your laptop first.", status: :not_found
    end

    send_file(
      APK_PATH,
      filename: "sure-mobile.apk",
      type: "application/vnd.android.package-archive",
      disposition: "attachment"
    )
  end

  private

    def ensure_local_network!
      return if request.local? || AirGapPolicy.local_host?(request.remote_ip)

      head :forbidden
    end

    def read_metadata
      return {} unless File.file?(META_PATH)

      JSON.parse(File.read(META_PATH, encoding: "bom|utf-8"))
    rescue JSON::ParserError
      {}
    end
end
