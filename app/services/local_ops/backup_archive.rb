# frozen_string_literal: true

require "json"
require "openssl"
require "base64"

module LocalOps
  # Creates and dry-run verifies a passphrase-encrypted JSON backup snapshot
  # (AES-256-GCM + PBKDF2-HMAC-SHA256) with zero external tools or cloud storage.
  class BackupArchive
    MAGIC = "SUREBACKUP1"
    ITERATIONS = 120_000

    def self.build_payload(family)
      {
        "schema_version" => "1.2",
        "exported_at" => Time.now.utc.iso8601,
        "family_name" => family&.name,
        "accounts" => family ? family.accounts.map { |a| { "name" => a.name, "type" => a.accountable_type, "balance" => a.balance.to_f, "currency" => a.currency } } : [],
        "settings" => {
          "ai_privacy_mask_mode" => (Setting.ai_privacy_mask_mode rescue nil),
          "ai_privacy_mask_amounts" => (Setting.ai_privacy_mask_amounts rescue false),
          "indian_numbering_enabled" => (Setting.indian_numbering_enabled rescue true),
          "upstream_repos_json" => (Setting.upstream_repos_json rescue nil),
          "indian_sinking_funds_json" => (Setting.indian_sinking_funds_json rescue nil),
          "indian_fixed_income_json" => (Setting.indian_fixed_income_json rescue nil),
          "indian_friend_splits_json" => (Setting.indian_friend_splits_json rescue nil),
          "indian_tax_deductions_json" => (Setting.indian_tax_deductions_json rescue nil),
          "indian_warranties_json" => (Setting.indian_warranties_json rescue nil)
        }
      }
    end

    def self.encrypt(payload_hash, passphrase:)
      pass = passphrase.to_s
      raise ArgumentError, "Passphrase must be at least 8 characters" if pass.length < 8

      salt = OpenSSL::Random.random_bytes(16)
      iv = OpenSSL::Random.random_bytes(12)
      key = OpenSSL::KDF.pbkdf2_hmac(pass, salt: salt, iterations: ITERATIONS, length: 32, hash: "sha256")

      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.encrypt
      cipher.key = key
      cipher.iv = iv
      ciphertext = cipher.update(JSON.generate(payload_hash)) + cipher.final
      tag = cipher.auth_tag

      envelope = {
        "magic" => MAGIC,
        "kdf" => "pbkdf2-sha256",
        "iterations" => ITERATIONS,
        "salt" => Base64.strict_encode64(salt),
        "iv" => Base64.strict_encode64(iv),
        "tag" => Base64.strict_encode64(tag),
        "data" => Base64.strict_encode64(ciphertext)
      }
      JSON.generate(envelope)
    end

    def self.decrypt_and_verify(envelope_json, passphrase:)
      env = JSON.parse(envelope_json.to_s)
      raise ArgumentError, "Not a valid Sure backup archive" unless env["magic"] == MAGIC

      salt = Base64.strict_decode64(env.fetch("salt"))
      iv = Base64.strict_decode64(env.fetch("iv"))
      tag = Base64.strict_decode64(env.fetch("tag"))
      data = Base64.strict_decode64(env.fetch("data"))
      iters = env.fetch("iterations", ITERATIONS).to_i

      key = OpenSSL::KDF.pbkdf2_hmac(passphrase.to_s, salt: salt, iterations: iters, length: 32, hash: "sha256")
      decipher = OpenSSL::Cipher.new("aes-256-gcm")
      decipher.decrypt
      decipher.key = key
      decipher.iv = iv
      decipher.auth_tag = tag

      plaintext = decipher.update(data) + decipher.final
      JSON.parse(plaintext)
    rescue OpenSSL::Cipher::CipherError
      raise ArgumentError, "Invalid passphrase or corrupted backup file"
    end
  end
end
