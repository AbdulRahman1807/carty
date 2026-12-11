# frozen_string_literal: true

module Ai
  # A chat waits on the language model inside the web request (up to about 25 seconds). Each web
  # process runs at most `limit` chats at once, so two of its threads are always free for checkout,
  # payment confirmation and the payment webhooks. A chat beyond that is turned away at once.
  module ChatCapacity
    # All but two of the web process's threads (puma.rb: RAILS_MAX_THREADS, otherwise 3), and
    # never fewer than one.
    def self.limit
      threads = ENV["RAILS_MAX_THREADS"].to_s.strip
      threads = threads.match?(/\A[1-9]\d*\z/) ? threads.to_i : 3
      [threads - 2, 1].max
    end

    SLOTS = Concurrent::Semaphore.new(limit)

    # Runs the block in a free slot and returns true, or returns false at once if none is free.
    def self.run
      return false unless SLOTS.try_acquire

      begin
        yield
      ensure
        SLOTS.release
      end
      true
    end
  end
end
