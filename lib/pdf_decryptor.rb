# frozen_string_literal: true

require "open3"
require "pdf/reader"
require "stringio"
require "tempfile"

# Locally decrypts password-protected PDFs using qpdf (never stores passwords).
class PdfDecryptor
  class Error < StandardError; end
  class PasswordRequiredError < Error; end
  class IncorrectPasswordError < Error; end

  MAX_PDF_HEADER_SCAN = 1024

  def self.decrypt(pdf_bytes, password: nil)
    new(pdf_bytes, password: password).decrypt
  end

  def initialize(pdf_bytes, password: nil)
    @bytes = pdf_bytes.to_s.b
    @password = password.to_s
  end

  def decrypt
    raise Error, "File is not a valid PDF" unless valid_pdf_bytes?(@bytes)
    return @bytes unless encrypted?

    decrypt_with_qpdf
  end

  private

    def valid_pdf_bytes?(bytes)
      bytes.byteslice(0, MAX_PDF_HEADER_SCAN).to_s.include?("%PDF-")
    end

    def encrypted?
      PDF::Reader.new(StringIO.new(@bytes))
      false
    rescue PDF::Reader::EncryptedPDFError
      true
    rescue PDF::Reader::MalformedPDFError, PDF::Reader::UnsupportedFeatureError
      # Fall back to qpdf check in case PDF::Reader choked on modern xref/encryption
      @bytes.include?("/Encrypt")
    end

    def decrypt_with_qpdf
      in_file = Tempfile.new([ "sure_pdf_in", ".pdf" ], binmode: true)
      out_file = Tempfile.new([ "sure_pdf_out", ".pdf" ], binmode: true)
      pw_file = Tempfile.new([ "sure_pdf_pw", ".txt" ], binmode: true)

      in_file.write(@bytes)
      in_file.flush
      pw_file.write(@password)
      pw_file.flush
      File.chmod(0o600, in_file.path, out_file.path, pw_file.path)

      _stdout, stderr, status = Open3.capture3(
        "qpdf",
        "--password-file=#{pw_file.path}",
        "--decrypt",
        in_file.path,
        out_file.path
      )

      # qpdf exits 0 on clean success, 3 on success with minor PDF warnings
      if (status.exitstatus == 0 || status.exitstatus == 3) && File.size?(out_file.path)
        decrypted = File.binread(out_file.path)
        return decrypted if valid_pdf_bytes?(decrypted)
      end

      if stderr.match?(/invalid password|incorrect password/i)
        raise PasswordRequiredError, "This PDF is password-protected. Please enter its password." if @password.empty?
        raise IncorrectPasswordError, "Incorrect PDF password. Please check the password and try again."
      end

      raise PasswordRequiredError, "This PDF is password-protected. Please enter its password." if @password.empty?
      raise Error, "Could not decrypt PDF (#{stderr.lines.first&.strip || "exit #{status.exitstatus}"})"
    rescue Errno::ENOENT
      raise Error, "PDF decryption tool (qpdf) is not installed in this environment."
    ensure
      [ in_file, out_file, pw_file ].compact.each do |f|
        f.close!
      rescue StandardError
        nil
      end
    end
end
