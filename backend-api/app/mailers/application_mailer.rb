class ApplicationMailer < ActionMailer::Base
  default from: ENV.fetch("MAILER_SENDER", "orders@cartyshop.store")
  layout "mailer"
end
