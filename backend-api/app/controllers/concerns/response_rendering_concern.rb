# The one way a controller answers with JSON, so every endpoint has the same envelope:
#
#   success: { success: true,  message:, data: }
#   failure: { success: false, error:,   data: }
#
# `error` is a sentence, or a list of them when a form needs each problem on its own line; `data` on a failure carries
# anything the client needs besides the message (the "coming soon" store details, an import's
# row-by-row report). The message and HTTP status come from config/locales (`responses.<key>`),
# and either can be given per call.
#
# Two endpoints answer in a shape their caller dictates and render it directly, each with a
# comment saying so: the Razorpay webhook (PaymentsController#webhook) and the health probe
# (HealthController#show).
module ResponseRenderingConcern
  extend ActiveSupport::Concern

  def render_error(response_key = nil, custom_message = nil, custom_status = nil, data: nil)
    response_key = "common.error" if response_key.blank?
    response = i18n_response(response_key)
    message = custom_message || response[:message]
    status = custom_status || response[:status]
    render json: { success: false, error: message, data: data }, status: status
  end

  def render_success(data = nil, response_key = nil, custom_message = nil, custom_status = nil)
    response_key = "common.success" if response_key.blank?
    response = i18n_response(response_key)
    message = custom_message || response[:message]
    status = custom_status || response[:status]
    render json: { success: true, message: message, data: data }, status: status
  end

  # Renders a record the controller just saved or looked up: nothing found is a 404, a record
  # with validation errors a 422 listing them, anything else a success carrying the record.
  def render_record(data, response_key = nil, custom_message = nil, custom_status = nil)
    response_key = "common.success" if response_key.blank?
    if data.is_a?(Hash) && data[:error]
      render_error("common.operation_failed", data[:error], custom_status || :unprocessable_entity)
    elsif data.nil?
      render_error("common.not_found", custom_message, custom_status)
    elsif data.respond_to?(:errors) && data.errors.present?
      error_message = data.errors.full_messages.join(", ")
      render_error("common.validation_error", error_message, custom_status || :unprocessable_entity)
    else
      render_success(data, response_key, custom_message, custom_status)
    end
  end

  private

  def i18n_response(key)
    response = I18n.t("responses.#{key}", default: nil)
    raise KeyError, "Translation key 'responses.#{key}' is missing." if response.nil?
    { message: response[:message], status: response[:status] }
  end
end
