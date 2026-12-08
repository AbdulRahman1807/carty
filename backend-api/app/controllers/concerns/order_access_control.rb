# frozen_string_literal: true

# Who may act on an order: the store team and the customer it belongs to, or, for a guest order,
# whoever holds its guest token (handed out when it was placed, or by an order lookup). The
# token is read from the X-Guest-Order-Token header, or from the body of a write request.
#
#   return unless authorize_order_access!(order)
module OrderAccessControl
  private

  # Renders the refusal and returns false when the request may not act on the order.
  def authorize_order_access!(order)
    target_org = current_user&.organization || Current.store || Organization.current_store
    unless target_org && order.org_id == target_org.id
      render_error("common.forbidden", "Not authorized to access this order", :forbidden)
      return false
    end

    return authorize_signed_in_user(order) if current_user.present?

    authorize_guest(order)
  end

  def authorize_signed_in_user(order)
    return true if current_user.store_team? && order.org_id == current_user.org_id
    return true if order.user_id == current_user.id

    render_error("common.forbidden", "Not authorized to access this order", :forbidden)
    false
  end

  # Only a guest order can be reached without signing in, and only with its token.
  def authorize_guest(order)
    unless order.guest?
      render_error("common.unauthorized", "Authentication required for this order", :unauthorized)
      return false
    end

    return true if order.valid_guest_token?(extract_guest_token)

    render_error("common.unauthorized", "Valid guest order authorization token is required", :unauthorized)
    false
  end

  def extract_guest_token
    token = request.headers["X-Guest-Order-Token"].presence
    token = token.sub(/\ABearer\s+/i, "") if token.present?
    if token.blank? && (request.post? || request.patch? || request.put?)
      token = params[:guest_token].presence || params.dig(:order, :guest_token).presence
    end
    token&.strip
  end
end
