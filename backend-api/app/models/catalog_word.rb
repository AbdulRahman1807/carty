# frozen_string_literal: true

# One word of a store's catalogue vocabulary and how many active products use it (see
# Ai::CatalogVocabulary). Rows are written only by the background refresh.
class CatalogWord < ApplicationRecord
  belongs_to :organization, foreign_key: :org_id, inverse_of: false
end
