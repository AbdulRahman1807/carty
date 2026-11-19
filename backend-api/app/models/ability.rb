class Ability
  include CanCan::Ability

  def initialize(user)
    alias_action :autocomplete, :timeline, to: :read
    alias_action :processing, :ship, :deliver, :return_to_origin, to: :update

    store_id = Current.store&.id || user&.org_id

    if store_id
      can :read, [Category, Product], org_id: store_id
      can :read, ProductVariant, product: { org_id: store_id }
      can :read, Review, status: "approved", org_id: store_id
    end

    return unless user

    if user.store_team?
      # Owners and staff both run the shop day to day. Money issued by hand, settings and the
      # team are owner-only and checked in their controllers (StoreTeamAccess#require_owner!).
      can :manage, [Category, Product, Order, Review, Address, OrderFulfillmentEvent, OrderReturn, OrderReturnItem], org_id: user.org_id
      # Merchandising: collections and what the storefront shows (banners, announcements, homepage).
      can :manage, [Collection, Banner, Announcement, HomepageSection], org_id: user.org_id
      can :manage, ProductVariant, product: { org_id: user.org_id }
      can :read, Payment, order: { org_id: user.org_id }
      can [:read, :update], User, id: user.id, org_id: user.org_id
      # Customer accounts. Team accounts are managed through Admin::TeamMembersController.
      can [:read, :update], User, role: "customer", org_id: user.org_id

      if user.owner?
        can :manage, Payment, order: { org_id: user.org_id }
        can :destroy, User, role: "customer", org_id: user.org_id
      end

    elsif user.customer?
      can :read, [Category, Product], org_id: user.org_id
      can :read, ProductVariant, product: { org_id: user.org_id }
      can :read, User, id: user.id, org_id: user.org_id
      can :update, User, id: user.id, org_id: user.org_id
      can :manage, Address, user_id: user.id, org_id: user.org_id
      can :create, Order
      can [:read, :cancel, :timeline, :return_request], Order, user_id: user.id, org_id: user.org_id
      can :create, Review
      can [:read, :update, :destroy], Review, user_id: user.id, org_id: user.org_id
      can :create, OrderReturn
      can :read, OrderReturn, user_id: user.id, org_id: user.org_id
      can :read, OrderFulfillmentEvent, order: { user_id: user.id, org_id: user.org_id }
    end
  end
end
