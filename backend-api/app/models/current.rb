# frozen_string_literal: true

# app/models/current.rb
# Thread-isolated runtime attributes for the current request.
class Current < ActiveSupport::CurrentAttributes
  attribute :user
  attribute :store
  attribute :request_ip, :request_id

  def store
    super || (self.store = Organization.current_store)
  end
end
