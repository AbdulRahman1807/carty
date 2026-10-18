# app/serializer/address_blueprint.rb
# frozen_string_literal: true

class AddressBlueprint < Blueprinter::Base
  identifier :id

  fields :full_name,
         :phone_number,
         :address_line_1,
         :address_line_2,
         :city,
         :state,
         :postal_code,
         :country,
         :is_default,
         :address_type,
         :created_at,
         :updated_at
end
