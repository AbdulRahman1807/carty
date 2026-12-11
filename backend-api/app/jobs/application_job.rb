class ApplicationJob < ActiveJob::Base
  # Postgres aborts one side of a deadlock (e.g. a stock release meeting a checkout); its
  # transaction rolled back, so running the job again is safe.
  DEADLOCK_ATTEMPTS = 3
  retry_on ActiveRecord::Deadlocked, wait: :polynomially_longer, attempts: DEADLOCK_ATTEMPTS

  # Most jobs are safe to ignore if the underlying records are no longer available
  # discard_on ActiveJob::DeserializationError
end
