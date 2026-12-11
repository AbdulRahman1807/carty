# frozen_string_literal: true

module Api
  module V1
    module Admin
      # Imports a product spreadsheet (ProductCsv::Importer). The admin sends the file twice: first
      # with preview=true to see the errors and what would change, then to import it.
      class ProductImportsController < ApplicationController
        before_action :require_store_team!

        # POST /api/v1/admin/product_import (multipart: file, preview, update_stock)
        def create
          file = params.expect(:file)
          return render_error("common.validation_error", "Choose a CSV file to import.", :unprocessable_content) unless file.respond_to?(:read)

          importer = ProductCsv::Importer.new(store: current_store, actor: current_user, file: file, update_stock: flag?(:update_stock))
          result = preview? ? importer.preview : importer.import!
          # A preview that finds errors still succeeded; an import that finds them saved nothing.
          if result.ok? || preview?
            render_success(result.as_json)
          else
            render_error("common.validation_error", "The file has errors; nothing was imported.", data: result.as_json)
          end
        end

        private

        def preview? = flag?(:preview)

        def flag?(name)
          ActiveModel::Type::Boolean.new.cast(params[name]) == true
        end
      end
    end
  end
end
