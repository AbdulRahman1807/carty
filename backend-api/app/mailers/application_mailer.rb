class ApplicationMailer < ActionMailer::Base
  # The sending address must be on a domain verified with the mail provider, so it comes from
  # MAILER_SENDER (required in production, see action_mailer_production_check.rb), shown with
  # the store's name. Customer replies go to the store's support email (see CustomerMailer).
  default from: -> { self.class.sender_address }
  layout "mailer"
  helper EmailHelper  # for the templates
  include EmailHelper # for building subjects and line items in the mailers

  def self.sender_address
    sender = ENV["MAILER_SENDER"].to_s.strip.presence || "no-reply@localhost"
    return sender if sender.include?("<")

    name = Organization.current_store&.name.presence
    name ? ActionMailer::Base.email_address_with_name(sender, name) : sender
  end
end
