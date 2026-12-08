# frozen_string_literal: true

# What a payment service tells its controller: the data for a success, or why it refused. Both
# carry the response key (config/locales), an optional message and the HTTP status, so the
# controller renders either with render_success / render_error and decides nothing itself.
PaymentResult = Struct.new(:success, :data, :key, :message, :status, keyword_init: true) do
  def self.success(data, key:, message: nil, status: nil)
    new(success: true, data: data, key: key, message: message, status: status)
  end

  def self.failure(key, message, status)
    new(success: false, key: key, message: message, status: status)
  end

  def success? = success
end
