# Preview team emails at http://localhost:3000/rails/mailers/team_mailer
# Uses real records in the development database (read-only; the member is not saved).
class TeamMailerPreview < ActionMailer::Preview
  def invitation
    owner = User.owner.order(:created_at).first || raise("Create an owner in development first (store:bootstrap_admin)")
    member = User.new(organization: owner.organization, email_address: "new.staff@example.com", name: "Asha Rao",
                      role: "staff", invited_at: Time.current, password: SecureRandom.hex(16))
    TeamMailer.invitation(member, invited_by: owner)
  end
end
