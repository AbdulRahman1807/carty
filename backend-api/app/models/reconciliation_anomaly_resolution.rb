# app/models/reconciliation_anomaly_resolution.rb
# frozen_string_literal: true

class ReconciliationAnomalyResolution < ApplicationRecord
  # What the admin screen offers (fixed: records corrected or refunded; no_action_needed: checked,
  # nothing wrong). Older entries may name other actions.
  ACTIONS = %w[fixed no_action_needed].freeze

  belongs_to :reconciliation_anomaly
  belongs_to :admin_user, class_name: "User", optional: true

  validates :resolution_action, presence: true
  validates :notes, presence: true

  attr_readonly :reconciliation_anomaly_id, :admin_user_id, :resolution_action, :notes, :created_at

  def readonly?
    !new_record?
  end

  before_update  { throw :abort }
  before_destroy { throw :abort }
end
