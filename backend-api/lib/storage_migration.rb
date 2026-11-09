# frozen_string_literal: true

# Copies Active Storage files between services configured in config/storage.yml and repoints
# their blobs (service_name), e.g. before switching ACTIVE_STORAGE_SERVICE from "local" to
# "amazon". Blobs keep their key, so existing URLs (rails_blob_path) keep working.
#
# Safe to re-run: files already on the target are not re-uploaded; every blob's checksum is
# verified on the target before it is repointed. Source files are never deleted.
class StorageMigration
  def initialize(from:, to:, dry_run: false)
    raise ArgumentError, "usage: storage:migrate[from,to]" if from.blank? || to.blank? || from.to_s == to.to_s

    @from = from.to_s
    @to = to.to_s
    @dry_run = dry_run
    @source = ActiveStorage::Blob.services.fetch(@from)
    @target = ActiveStorage::Blob.services.fetch(@to)
  end

  def run
    counts = { copied: 0, already_present: 0, failed: 0, dry_run: @dry_run }

    ActiveStorage::Blob.where(service_name: @from).find_each do |blob|
      if @dry_run
        counts[:copied] += 1
        next
      end

      begin
        if @target.exist?(blob.key)
          counts[:already_present] += 1
        else
          @source.open(blob.key, checksum: blob.checksum) do |file|
            @target.upload(blob.key, file, checksum: blob.checksum, content_type: blob.content_type)
          end
          counts[:copied] += 1
        end

        raise "checksum mismatch on #{@to}" unless verified_on_target?(blob)

        blob.update_columns(service_name: @to) # rubocop:disable Rails/SkipsModelValidations
      rescue StandardError => e
        counts[:failed] += 1
        Rails.logger.error("[storage:migrate] blob #{blob.id} (#{blob.key}) failed: #{e.message}")
      end
    end

    counts
  end

  private

  def verified_on_target?(blob)
    return true if blob.checksum.blank?

    digest = OpenSSL::Digest.new("MD5")
    @target.download(blob.key) { |chunk| digest << chunk }
    digest.base64digest == blob.checksum
  end
end
