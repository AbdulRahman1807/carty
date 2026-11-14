# frozen_string_literal: true

# Who may use the admin panel, and for what. Owners and staff are the store team; owners alone
# handle settings, the team, the activity log and refunds issued by hand (see User and Ability).
#
#   before_action :require_store_team!
#   before_action :require_owner!, only: [:refund]
module StoreTeamAccess
  extend ActiveSupport::Concern

  private

  def store_team_member?
    current_user.present? && current_user.store_team_of?(current_store)
  end

  def store_owner?
    current_user.present? && current_user.owner_of?(current_store)
  end

  def require_store_team!
    return if store_team_member?

    render json: { success: false, error: "Forbidden: store team access required" }, status: :forbidden
  end

  def require_owner!
    return if store_owner?

    render json: { success: false, error: "Forbidden: only the store owner can do this" }, status: :forbidden
  end
end
