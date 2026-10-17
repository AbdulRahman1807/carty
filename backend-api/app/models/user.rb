class User < ApplicationRecord
  has_secure_password
  generates_token_for :password_reset, expires_in: 15.minutes do
    password_salt&.last(10)
  end
  has_many :sessions, dependent: :destroy
  has_many :orders, dependent: :destroy
  has_one :cart, dependent: :destroy

  enum :role, {
    admin: "admin",
    manager: "manager",
    user: "user",
    customer: "customer"
  }
  

  validates :role, inclusion: { in: roles.keys }
  validates :password, length: { minimum: 8 }, if: -> { new_record? || !password.nil? }
  validates :email_address, uniqueness: { message: "is already in use" }
  validates :phone_number, uniqueness: { message: "is already in use" }, allow_blank: true
  validates :name, uniqueness: { message: "is already in use" }, allow_blank: true

  belongs_to :organization, foreign_key: :org_id
  normalizes :email_address, with: ->(e) { e.strip.downcase }
  normalizes :phone_number, with: ->(phone) { phone.to_s.gsub(/\D/, "") }
end



