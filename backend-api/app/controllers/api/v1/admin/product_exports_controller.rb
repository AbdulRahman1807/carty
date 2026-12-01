# frozen_string_literal: true

module Api
  module V1
    module Admin
      # The store's products as a spreadsheet (ProductCsv), for editing and importing back.
      class ProductExportsController < ApplicationController
        before_action :require_store_team!

        # GET /api/v1/admin/product_export
        def show
          send_data ProductCsv::Exporter.new(current_store).to_csv,
                    filename: "products-#{Time.zone.today.iso8601}.csv",
                    type: "text/csv; charset=utf-8",
                    disposition: "attachment"
        end
      end
    end
  end
end
