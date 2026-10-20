# app/controllers/concerns/authentication.rb
module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :authenticate_request!
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :authenticate_request!, **options
    end
  end

  private

  # ---- Core Auth ----

  def authenticate_request!
    authenticate_with_token || render_unauthorized
  end

  def authenticate_with_token
    current_user.present?
  end

  # ---- Helpers ----

  def bearer_token
    auth_header = request.headers["Authorization"]
    return unless auth_header&.start_with?("Bearer ")

    auth_header.split(" ").last
  end

  def current_user
    Current.user ||= begin
      if (token = bearer_token) && (payload = JsonWebToken.decode(token))
        user = User.find_by(id: payload[:user_id])
        return nil if user.nil? || user.deleted?
        if user.password_changed_at.present? && payload[:auth_time].to_i < user.password_changed_at.to_i
          return nil
        end

        # Token integrity verification:
        # 1. If token claims an organization, it must match user's current org_id
        if payload[:org_id].present? && payload[:org_id].to_i != user.org_id
          return nil
        end

        # 2. If token claims a role, it must match user's current role (prevents privilege retention after role change)
        if payload[:role].present? && payload[:role].to_s != user.role.to_s
          return nil
        end

        user
      end
    end
  end

  def current_store
    Current.store ||= Organization.current_store
  end
  alias_method :current_org, :current_store

  # ---- Errors ----

  def render_unauthorized
    render json: { error: "Authentication required" }, status: :unauthorized
  end
end
