namespace :orders do
  desc "Expire unpaid pending orders past expires_at and release reserved inventory"
  task expire_unpaid: :environment do
    batch_size = (ENV["BATCH_SIZE"] || 100).to_i
    result = ExpireUnpaidOrdersJob.perform_now(batch_size)
    puts "Orders expiration complete: #{result[:expired]} expired, #{result[:errors]} errors out of #{result[:processed]} checked."
  end
end
