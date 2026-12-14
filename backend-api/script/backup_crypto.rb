#!/usr/bin/env ruby
# frozen_string_literal: true

require "openssl"
require "digest"
require "fileutils"
require "securerandom"

# Everything written here is a backup or a decrypted one: readable by this user only, from the
# moment the file exists.
File.umask(0o077)

# AES-256-GCM Authenticated Encryption Helper for Database Backups
# File Format:
#   [12 bytes: IV] + [16 bytes: GCM Auth Tag] + [Ciphertext stream]

CHUNK_SIZE = 64 * 1024 # 64 KB streaming buffer
IV_LENGTH = 12         # 96 bits standard for AES-GCM
TAG_LENGTH = 16        # 128 bits standard for AES-GCM

def resolve_key
  key_file = ENV["BACKUP_ENCRYPTION_KEY_FILE"].to_s.strip
  env_key = ENV["BACKUP_ENCRYPTION_KEY"].to_s.strip

  key_material = if !env_key.empty?
                   env_key
  elsif !key_file.empty? && File.exist?(key_file)
                   File.read(key_file).strip
  end

  # rubocop:disable Rails/Blank
  if key_material.nil? || key_material.empty?
    warn "❌ ERROR: BACKUP_ENCRYPTION_KEY or valid BACKUP_ENCRYPTION_KEY_FILE must be provided."
    exit 1
  end
  # rubocop:enable Rails/Blank

  # Derive strict 256-bit (32 bytes) key using SHA-256
  Digest::SHA256.digest(key_material)
end

def encrypt_file(input_path, output_path, key)
  raise ArgumentError, "Input file not found: #{input_path}" unless File.exist?(input_path)

  cipher = OpenSSL::Cipher.new("aes-256-gcm")
  cipher.encrypt
  cipher.key = key
  iv = cipher.random_iv

  # Temporary file to guarantee atomic write
  tmp_output = "#{output_path}.tmp_#{SecureRandom.hex(6)}"
  completed = false

  begin
    File.open(input_path, "rb") do |in_f|
      File.open(tmp_output, "wb") do |out_f|
        # Write IV placeholder + Tag placeholder, then ciphertext
        # In GCM, the tag is only available AFTER cipher.final, so we write:
        # [12 bytes IV] + [16 bytes dummy tag] + [ciphertext...]
        out_f.write(iv)
        out_f.write("\x00" * TAG_LENGTH)

        while (chunk = in_f.read(CHUNK_SIZE))
          out_f.write(cipher.update(chunk))
        end
        out_f.write(cipher.final)

        # Obtain GCM authentication tag
        auth_tag = cipher.auth_tag(TAG_LENGTH)

        # Seek back to write the real auth tag at offset 12
        out_f.seek(IV_LENGTH, IO::SEEK_SET)
        out_f.write(auth_tag)
      end
    end

    FileUtils.mv(tmp_output, output_path)
    File.chmod(0600, output_path)
    completed = true
    puts "✅ Authenticated encryption (AES-256-GCM) complete: #{output_path}"
  ensure
    FileUtils.rm_f(tmp_output) unless completed
  end
end

def decrypt_file(input_path, output_path, key)
  raise ArgumentError, "Encrypted input file not found: #{input_path}" unless File.exist?(input_path)

  file_size = File.size(input_path)
  if file_size < (IV_LENGTH + TAG_LENGTH)
    warn "❌ ERROR: Encrypted file is too small to contain a valid IV and authentication tag."
    exit 2
  end

  decipher = OpenSSL::Cipher.new("aes-256-gcm")
  decipher.decrypt
  decipher.key = key

  tmp_output = "#{output_path}.tmp_#{SecureRandom.hex(6)}"
  completed = false

  begin
    File.open(input_path, "rb") do |in_f|
      iv = in_f.read(IV_LENGTH)
      auth_tag = in_f.read(TAG_LENGTH)

      decipher.iv = iv
      decipher.auth_tag = auth_tag

      File.open(tmp_output, "wb") do |out_f|
        while (chunk = in_f.read(CHUNK_SIZE))
          out_f.write(decipher.update(chunk))
        end

        begin
          out_f.write(decipher.final)
        rescue OpenSSL::Cipher::CipherError => e
          # GCM tag verification failed - ciphertext was tampered with or key is wrong!
          out_f.close
          FileUtils.rm_f(tmp_output)
          warn "❌ CRYPTOGRAPHIC INTEGRITY ERROR: Tampered backup detected! Tag verification failed: #{e.message}"
          exit 3
        end
      end
    end

    FileUtils.mv(tmp_output, output_path)
    File.chmod(0600, output_path)
    completed = true
    puts "✅ Authenticated decryption (AES-256-GCM) verified: #{output_path}"
  ensure
    FileUtils.rm_f(tmp_output) unless completed
  end
end

if __FILE__ == $PROGRAM_NAME
  action = ARGV[0]
  input_path = ARGV[1]
  output_path = ARGV[2]

  unless %w[encrypt decrypt fingerprint].include?(action) && (action == "fingerprint" || (input_path && output_path))
    warn "Usage: #{$PROGRAM_NAME} <encrypt|decrypt|fingerprint> [input_file] [output_file]"
    exit 1
  end

  key = resolve_key

  case action
  when "encrypt"
    encrypt_file(input_path, output_path, key)
  when "decrypt"
    decrypt_file(input_path, output_path, key)
  when "fingerprint"
    puts Digest::SHA256.hexdigest(key)[0..15]
  end
end
