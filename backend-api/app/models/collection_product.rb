# frozen_string_literal: true

# A product hand-picked into a manual collection, at a position.
class CollectionProduct < ApplicationRecord
  belongs_to :collection
  belongs_to :product
end
