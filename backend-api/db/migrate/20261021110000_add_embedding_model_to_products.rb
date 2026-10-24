# frozen_string_literal: true

class AddEmbeddingModelToProducts < ActiveRecord::Migration[8.0]
  def change
    add_column :products, :embedding_model, :string
    add_index :products, :embedding_model
  end
end
