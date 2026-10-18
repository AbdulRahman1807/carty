# app/controllers/api/v1/addresses_controller.rb
# frozen_string_literal: true

module Api
  module V1
    class AddressesController < ApplicationController
      include Authorization
      include ResponseRenderingConcern

      before_action :set_address, only: [:show, :update, :destroy, :set_default]

      # GET /api/v1/addresses
      def index
        addresses = current_user.addresses.default_first
        addresses = addresses.where(address_type: params[:address_type]) if params[:address_type].present?

        render_success(
          AddressBlueprint.render_as_json(addresses),
          nil,
          "Addresses retrieved successfully"
        )
      end

      # POST /api/v1/addresses
      def create
        address = current_user.addresses.build(address_params)
        address.org_id = current_user.org_id

        # If this is user's first address of this type, make it default automatically
        if current_user.addresses.where(address_type: address.address_type).none?
          address.is_default = true
        end

        if address.save
          render_success(
            AddressBlueprint.render_as_json(address),
            nil,
            "Address created successfully",
            :created
          )
        else
          render_error("common.validation_error", address.errors.full_messages.join(", "), :unprocessable_entity)
        end
      end

      # GET /api/v1/addresses/:id
      def show
        render_success(
          AddressBlueprint.render_as_json(@address),
          nil,
          "Address retrieved successfully"
        )
      end

      # PATCH/PUT /api/v1/addresses/:id
      def update
        if @address.update(address_params)
          render_success(
            AddressBlueprint.render_as_json(@address),
            nil,
            "Address updated successfully"
          )
        else
          render_error("common.validation_error", @address.errors.full_messages.join(", "), :unprocessable_entity)
        end
      end

      # DELETE /api/v1/addresses/:id
      def destroy
        @address.destroy!
        render_success(nil, nil, "Address deleted successfully")
      end

      # PATCH /api/v1/addresses/:id/set_default
      def set_default
        @address.make_default!
        render_success(
          AddressBlueprint.render_as_json(@address),
          nil,
          "Default address updated successfully"
        )
      end

      private

      def set_address
        @address = current_user.addresses.find_by(id: params[:id])
        return if @address

        render_error("common.not_found", "Address not found", :not_found)
      end

      def address_params
        params.require(:address).permit(
          :full_name,
          :phone_number,
          :address_line_1,
          :address_line_2,
          :city,
          :state,
          :postal_code,
          :country,
          :is_default,
          :address_type
        )
      end
    end
  end
end
