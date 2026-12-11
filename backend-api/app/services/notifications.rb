# frozen_string_literal: true

# Entry point for sending a transactional email: Notifications.deliver_later("order_shipped", order).
#
# The job is enqueued only once every open database transaction has committed, so an email is
# never sent for a change that was rolled back (e.g. a status update that failed validation
# later in the same transaction), and the job never runs before the data it reads is visible.
# Outside a transaction it is enqueued immediately.
module Notifications
  def self.deliver_later(type, record, params = {})
    entry = Catalog.fetch(type)
    unless record.is_a?(entry.record_class.constantize)
      raise ArgumentError, "#{type} is about a #{entry.record_class}, got #{record.class.name}"
    end

    record_type = record.class.name
    record_id = record.id
    job_params = params.to_h.deep_stringify_keys
    # Decided now, from the record as this transaction sees it (e.g. the flag just recorded).
    dedupe_key = entry.dedupe_key ? entry.dedupe_key.call(record, job_params).to_s : ""
    ActiveRecord.after_all_transactions_commit do
      NotificationJob.perform_later(entry.type, record_type, record_id, job_params, dedupe_key)
    end
  end
end
