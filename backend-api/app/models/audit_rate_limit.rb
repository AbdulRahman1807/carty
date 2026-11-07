# app/models/audit_rate_limit.rb
# frozen_string_literal: true

class AuditRateLimit < ApplicationRecord
  validates :bucket_hour, presence: true, uniqueness: true
  validates :requests_count, presence: true, numericality: { greater_than_or_equal_to: 0 }
end
