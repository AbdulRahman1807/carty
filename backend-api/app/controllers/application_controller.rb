class ApplicationController < ActionController::API
  include ActionController::Cookies
  include Authentication
  include StoreTeamAccess
  include ResponseRenderingConcern

  before_action :set_request_context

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

  # Read by ActivityEvent.record! so log entries say where an action came from.
  def set_request_context
    Current.request_ip = request.remote_ip
    Current.request_id = request.request_id
  end
end
