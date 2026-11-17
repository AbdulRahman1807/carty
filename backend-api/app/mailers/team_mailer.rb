# frozen_string_literal: true

# Emails about a person's place on the store team. The invitation link is generated when the
# email is rendered (like PasswordsMailer), so it is never stored anywhere.
class TeamMailer < ApplicationMailer
  ROLE_DESCRIPTIONS = {
    "owner" => "As an owner you can manage everything, including settings, payments, refunds and the team.",
    "staff" => "As staff you can manage products, categories, collections, the online store (homepage, banners, " \
               "announcements), orders, shipping, cancellations, returns and reviews.",
  }.freeze

  def invitation(member, invited_by:)
    store = member.organization || Organization.current_store
    @store_name = store&.name.presence || "Store"
    @member = member
    @inviter_name = invited_by&.name.presence || invited_by&.email_address || "The store owner"
    @role_label = member.role.to_s.capitalize
    @role_description = ROLE_DESCRIPTIONS.fetch(member.role.to_s, "")
    @accept_url = "#{Rails.configuration.client_url}/accept-invite/#{ERB::Util.url_encode(member.generate_token_for(:team_invitation))}"
    @expires_in_days = (User::INVITATION_TTL / 1.day).to_i

    mail(to: member.email_address, reply_to: invited_by&.email_address,
         subject: "#{@inviter_name} invited you to the #{@store_name} team")
  end
end
