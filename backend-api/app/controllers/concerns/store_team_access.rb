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

  # Before-action for the public storefront endpoints: a store that isn't published is open to
  # its own team only.
  def refuse_draft_store
    return unless current_store&.draft? && !store_team_member?

    render_error("storefront.draft")
  end

  def store_owner?
    current_user.present? && current_user.owner_of?(current_store)
  end

  def require_store_team!
    return if store_team_member?

    render_error("common.forbidden", "Forbidden: store team access required")
  end

  def require_owner!
    return if store_owner?

    render_error("common.forbidden", "Forbidden: only the store owner can do this")
  end
end
