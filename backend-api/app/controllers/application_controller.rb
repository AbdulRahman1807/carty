class ApplicationController < ActionController::API
  include ActionController::Cookies
  include Authentication
  include StoreTeamAccess
  include ResponseRenderingConcern

  before_action :set_request_context

  # Failures any action can raise, answered in the API's own envelope. A controller's rescue_from
  # for the same error takes precedence.
  rescue_from ActiveRecord::RecordNotFound do
    render_error("common.not_found", nil, :not_found)
  end

  rescue_from ActionController::ParameterMissing, ActionDispatch::Http::Parameters::ParseError do |error|
    render_error("common.bad_request", error.is_a?(ActionController::ParameterMissing) ? "Missing parameter: #{error.param}" : "The request body couldn't be read", :bad_request)
  end

  rescue_from ActiveRecord::RecordNotUnique do
    render_error("common.operation_failed", "This was changed by another request. Reload and try again.", :conflict)
  end

  rescue_from ImageUpload::UnreadableImage do |error|
    render_error("common.validation_error", error.message, :unprocessable_content)
  end

  # Added to each request's log line (lograge). Only what the request has already worked out: a
  # guest's request, or one that never asked who is signed in, has no user_id.
  def append_info_to_payload(payload)
    super
    payload[:request_id] = request.request_id
    payload[:remote_ip] = request.remote_ip
    payload[:user_id] = Current.user&.id
  end

  private

  # A request value that has to be plain text, such as a password or a link's token: a String
  # without NUL bytes, otherwise nil. A list or an object is never one, and a NUL byte makes
  # BCrypt and the database raise (a 500), so none of them get as far as being checked.
  def text_param(key)
    value = params[key]
    value if value.is_a?(String) && value.exclude?("\0")
  end

  # The cart or order lines a request sends, or nil when they aren't a list of objects of a
  # sensible length (each line costs a few queries to price).
  def line_items_param(value)
    return unless value.is_a?(Array) && value.size.between?(1, Order::MAX_LINES)

    value if value.all? { |line| line.respond_to?(:key?) }
  end

  # Read by ActivityEvent.record! so log entries say where an action came from.
  def set_request_context
    Current.request_ip = request.remote_ip
    Current.request_id = request.request_id
  end
end
