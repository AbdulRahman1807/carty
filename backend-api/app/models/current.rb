# frozen_string_literal: true

# app/models/current.rb
# Thread-isolated runtime attributes for the current request.
class Current < ActiveSupport::CurrentAttributes
  attribute :user
  attribute :store

  def store
    super || Organization.current_store
  end
end
