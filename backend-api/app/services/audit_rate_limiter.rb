# app/services/audit_rate_limiter.rb
# frozen_string_literal: true

class AuditRateLimiter
  HOURLY_AUDIT_BUDGET = 60

  # Atomically attempts to allocate one request token within the current fixed UTC clock-hour.
  # Returns true if token successfully allocated, false if hourly budget is exhausted.
  def self.consume_token!(max_hourly: HOURLY_AUDIT_BUDGET)
    current_hour = Time.current.utc.beginning_of_hour

    sql = ActiveRecord::Base.sanitize_sql_array([<<-SQL.squish, current_hour.iso8601, max_hourly.to_i])
      INSERT INTO audit_rate_limits (bucket_hour, requests_count, created_at, updated_at)
      VALUES (?, 1, NOW(), NOW())
      ON CONFLICT (bucket_hour)
      DO UPDATE SET requests_count = audit_rate_limits.requests_count + 1, updated_at = NOW()
      WHERE audit_rate_limits.requests_count < ?
      RETURNING requests_count;
    SQL

    result = ActiveRecord::Base.connection.execute(sql)
    result.ntuples > 0
  rescue StandardError => e
    Rails.logger.error("[AuditRateLimiter] Error consuming rate limit token: #{e.message}")
    false
  end

  # Advisory check only. Does not allocate a token.
  def self.has_budget?(max_hourly: HOURLY_AUDIT_BUDGET)
    current_count < max_hourly
  end

  def self.current_count
    current_hour = Time.current.utc.beginning_of_hour
    sql = ActiveRecord::Base.sanitize_sql_array([
      "SELECT requests_count FROM audit_rate_limits WHERE bucket_hour = ?",
      current_hour.iso8601,
    ])
    count = ActiveRecord::Base.connection.select_value(sql)
    count.to_i
  rescue StandardError => e
    Rails.logger.error("[AuditRateLimiter] Error reading current count: #{e.message}")
    HOURLY_AUDIT_BUDGET # Fail closed on database error
  end

  # Rolls back a consumed token for a confirmed local pre-dispatch failure
  def self.release_token!
    current_hour = Time.current.utc.beginning_of_hour
    sql = ActiveRecord::Base.sanitize_sql_array([<<-SQL.squish, current_hour.iso8601])
      UPDATE audit_rate_limits
      SET requests_count = GREATEST(0, requests_count - 1), updated_at = NOW()
      WHERE bucket_hour = ?;
    SQL
    ActiveRecord::Base.connection.execute(sql)
  rescue StandardError => e
    Rails.logger.error("[AuditRateLimiter] Error releasing rate limit token: #{e.message}")
  end
end
