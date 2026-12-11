# frozen_string_literal: true

# The store team: inviting owners and staff, changing their role and removing them. Every change
# is written to the activity log in the same transaction, and every change to an account's
# access signs that account out everywhere.
#
# An invited member chooses their own password from the emailed link (User :team_invitation
# token). Inviting an existing customer account also resets its password, so only whoever can
# read that inbox can sign in to an account with admin access.
class TeamMembershipService
  class TeamError < StandardError
    attr_reader :status_code

    def initialize(message, status_code = :unprocessable_entity)
      super(message)
      @status_code = status_code
    end
  end

  def self.invite!(store:, by:, email:, role:, name: nil)
    email = email.to_s.strip.downcase
    role = role.to_s
    raise TeamError, "Enter the email address to send the invitation to" if email.blank?
    raise TeamError, "Choose a role: owner or staff" unless role.in?(User::STORE_TEAM_ROLES)

    User.transaction do
      member = User.active.find_by(org_id: store.id, email_address: email)
      raise TeamError, "#{email} is already on your team" if member&.store_team?

      existing_account = member.present?
      member ||= User.new(organization: store, email_address: email)
      member.name = name.to_s.strip if name.present?
      member.role = role
      member.invited_at = Time.current
      member.invitation_accepted_at = nil
      reset_password(member)
      save_member!(member)
      UserSession.revoke_all_for!(member) if existing_account

      ActivityEvent.record!(action: "team.invited", actor: by, subject: member, store: store,
                            metadata: { role: role, existing_account: existing_account })
      TeamMailer.invitation(member, invited_by: by).deliver_later
      member
    end
  end

  # Sends the invitation again with a new link; earlier links stop working.
  def self.resend_invitation!(member:, by:)
    raise TeamError, "#{member.email_address} has already joined the team" unless member.invitation_pending?

    User.transaction do
      member.update!(invited_at: Time.current)
      ActivityEvent.record!(action: "team.invitation_resent", actor: by, subject: member, store: member.organization)
      TeamMailer.invitation(member, invited_by: by).deliver_later
      member
    end
  end

  def self.change_role!(member:, role:, by:)
    role = role.to_s
    raise TeamError, "Choose a role: owner or staff" unless role.in?(User::STORE_TEAM_ROLES)
    return member if member.role == role

    User.transaction do
      previous_role = member.role
      member.role = role
      save_member!(member)
      UserSession.revoke_all_for!(member)
      ActivityEvent.record!(action: "team.role_changed", actor: by, subject: member, store: member.organization,
                            changes: { "role" => { "from" => previous_role, "to" => role } })
      member
    end
  end

  # The account stays (with its orders, if any) as a customer account without admin access.
  def self.remove!(member:, by:)
    raise TeamError, "You can't remove yourself from the team. Ask another owner to do it." if member.id == by.id

    User.transaction do
      previous_role = member.role
      member.role = "customer"
      member.invited_at = nil
      member.invitation_accepted_at = nil
      save_member!(member)
      UserSession.revoke_all_for!(member)
      ActivityEvent.record!(action: "team.removed", actor: by, subject: member, store: member.organization,
                            changes: { "role" => { "from" => previous_role, "to" => "customer" } })
      member
    end
  end

  # The member with a still-valid invitation link, or nil.
  def self.find_invited(token)
    member = User.find_by_token_for(:team_invitation, token.to_s)
    member if member && !member.deleted? && member.store_team? && member.invitation_pending?
  end

  def self.accept_invitation!(token:, password:, password_confirmation:, name: nil)
    member = find_invited(token)
    raise TeamError.new("This invitation link is invalid or has expired. Ask the store owner to send a new one.", :not_found) unless member
    # has_secure_password ignores a blank password, which would accept the invitation and leave the
    # member with the random password set when they were invited.
    raise TeamError, "Choose a password" if password.blank?

    User.transaction do
      member.name = name.to_s.strip if name.present?
      member.password = password
      member.password_confirmation = password_confirmation
      member.password_changed_at = Time.current
      save_member!(member)
      complete_invitation!(member)
      member
    end
  end

  # Setting a password from the invitation (or a password reset) proves the member reads that
  # inbox, which is what the invitation was waiting for.
  def self.complete_invitation!(member)
    return unless member.invitation_pending?

    member.update!(invitation_accepted_at: Time.current, email_verified_at: member.email_verified_at || Time.current)
    UserSession.revoke_all_for!(member)
    ActivityEvent.record!(action: "team.invitation_accepted", actor: member, subject: member, store: member.organization)
  end

  def self.reset_password(member)
    random = SecureRandom.base58(40)
    member.password = random
    member.password_confirmation = random
    member.password_changed_at = Time.current
  end
  private_class_method :reset_password

  def self.save_member!(member)
    member.save!
  rescue ActiveRecord::RecordInvalid
    raise TeamError, member.errors.full_messages.to_sentence
  end
  private_class_method :save_member!
end
