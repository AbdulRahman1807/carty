# app/controllers/concerns/authorization.rb
module Authorization
  extend ActiveSupport::Concern

  included do
    rescue_from CanCan::AccessDenied do |_exception|
      render_error("common.forbidden")
    end
  end
end
