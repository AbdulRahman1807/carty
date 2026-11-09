# frozen_string_literal: true

# Copies Active Storage blobs between services and repoints them (see lib/storage_migration.rb).
#
#   bin/rails "storage:migrate[local,amazon]"            # copy + repoint
#   DRY_RUN=1 bin/rails "storage:migrate[local,amazon]"  # report only
namespace :storage do
  desc "Copy Active Storage blobs from one service to another and repoint them"
  task :migrate, %i[from to] => :environment do |_t, args|
    result = StorageMigration.new(from: args[:from], to: args[:to], dry_run: ENV["DRY_RUN"].present?).run
    puts "storage:migrate #{args[:from]} -> #{args[:to]}: #{result.inspect}"
    abort("storage:migrate finished with #{result[:failed]} failure(s)") if result[:failed].positive?
  end
end
