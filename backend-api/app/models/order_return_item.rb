# app/models/order_return_item.rb
# frozen_string_literal: true

class OrderReturnItem < ApplicationRecord
  belongs_to :order_return
  belongs_to :order_item

  validates :quantity, numericality: { only_integer: true, greater_than: 0 }
  validates :order_item_id, uniqueness: { scope: :order_return_id, message: "item is already included in this return request" }
end
