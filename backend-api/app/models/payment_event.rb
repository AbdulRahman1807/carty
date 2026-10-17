# app/models/payment_event.rb
class PaymentEvent < ApplicationRecord
  belongs_to :payment, optional: true

  validates :event_id, presence: true, uniqueness: true
  validates :event_type, presence: true
end
