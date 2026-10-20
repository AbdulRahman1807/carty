class Ability
  include CanCan::Ability

  def initialize(user)
    alias_action :autocomplete, :timeline, to: :read
    alias_action :processing, :ship, :deliver, to: :update

    store_id = Current.store&.id || user&.org_id

    if store_id
      can :read, [Category, Product], org_id: store_id
      can :read, ProductVariant, product: { org_id: store_id }
      can :read, Review, status: "approved", org_id: store_id
    end

    return unless user

    if user.admin?
      can :manage, [Category, Product, Order, Review, Address, OrderFulfillmentEvent, OrderReturn, OrderReturnItem], org_id: user.org_id
      can :manage, Payment, order: { org_id: user.org_id }
      can :manage, User, org_id: user.org_id
      can :manage, ProductVariant, product: { org_id: user.org_id }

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