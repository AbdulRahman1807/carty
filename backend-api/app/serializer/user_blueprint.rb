class UserBlueprint < Blueprinter::Base
  identifier :id

  fields :name,
         :email_address,
         :phone_number,
         :role,
         :org_id,
         :email_verified_at,
         :created_at,
         :updated_at

  field :email_verified do |user|
    user.email_verified?
  end
end
