class Ability
  include CanCan::Ability

  def initialize(user)
    alias_action :autocomplete, :timeline, to: :read
    alias_action :processing, :ship, :deliver, to: :update
    can :read, [Category, Product]
    can :read, Review, status: "approved"

    return unless user

    if user.admin?
      can :manage, [Category, Product, Order, Review, Address, OrderFulfillmentEvent, OrderReturn, OrderReturnItem], org_id: user.org_id
      can :manage, Payment
      can :manage, User

      can :manage, ProductVariant, product: { org_id: user.org_id }

    elsif user.customer?
      can :read, [Category, Product], org_id: user.org_id
      can :read, ProductVariant
      can :read, User, id: user.id
      can :update, User, id: user.id
      can :manage, Address, user_id: user.id, org_id: user.org_id
      can :create, Order
      can [:read, :cancel, :timeline, :return_request], Order, user_id: user.id
      can :create, Review
      can [:read, :update, :destroy], Review, user_id: user.id
      can :create, OrderReturn
      can :read, OrderReturn, user_id: user.id
      can :read, OrderFulfillmentEvent, order: { user_id: user.id }
    end
  end
end