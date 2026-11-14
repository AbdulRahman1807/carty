require "test_helper"

class Api::V1::Admin::TeamMembersControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionMailer::TestHelper

  setup do
    @org = organizations(:default)
    @owner = users(:admin)
    @staff = users(:staff)
    @customer = users(:customer)
    @headers = auth_headers_for(@owner)
  end

  def invite(email:, role: "staff", name: nil, headers: @headers)
    post api_v1_admin_team_members_url, params: { team_member: { email_address: email, name: name, role: role } }, headers: headers, as: :json
  end

  def invitation_token_for(user)
    user.reload.generate_token_for(:team_invitation)
  end

  test "lists the team, owners first, without customers" do
    get api_v1_admin_team_members_url, headers: @headers, as: :json
    assert_response :success

    members = response.parsed_body["data"]["data"]
    assert_equal %w[owner staff], members.pluck("role").uniq
    assert_includes members.pluck("id"), @staff.id
    assert_not_includes members.pluck("id"), @customer.id
    assert members.find { |m| m["id"] == @owner.id }["is_current_user"]
  end

  test "inviting a new person creates a pending staff account and emails them a link" do
    assert_enqueued_email_with TeamMailer, :invitation, params: nil, args: ->(args) { args.first.email_address == "asha@example.com" } do
      invite(email: " Asha@Example.com ", name: "Asha Rao")
    end
    assert_response :created

    member = User.find_by!(email_address: "asha@example.com")
    assert_equal "staff", member.role
    assert_equal "Asha Rao", member.name
    assert member.invitation_pending?
    assert_equal "invited", response.parsed_body["data"]["status"]

    event = ActivityEvent.where(action: "team.invited").last
    assert_equal @owner.id, event.actor_id
    assert_equal member, event.subject
    assert_equal({ "role" => "staff", "existing_account" => false }, event.metadata)
  end

  test "inviting an existing customer resets their password and signs them out" do
    customer_token = auth_headers_for(@customer)
    old_digest = @customer.password_digest

    invite(email: @customer.email_address, role: "staff")
    assert_response :created

    @customer.reload
    assert_equal "staff", @customer.role
    assert_not_equal old_digest, @customer.password_digest, "only whoever reads the inbox may sign in with admin access"
    assert_not UserSession.exists?(user_id: @customer.id, revoked_at: nil)

    get api_v1_me_url, headers: customer_token, as: :json
    assert_response :unauthorized
  end

  test "someone already on the team can't be invited again, and the role must be owner or staff" do
    invite(email: @staff.email_address)
    assert_response :unprocessable_entity
    assert_match "already on your team", response.parsed_body["error"]

    invite(email: "new@example.com", role: "customer")
    assert_response :unprocessable_entity
    assert_not User.exists?(email_address: "new@example.com")
  end

  test "resending an invitation sends a new link and the old one stops working" do
    invite(email: "late@example.com")
    member = User.find_by!(email_address: "late@example.com")
    old_token = invitation_token_for(member)

    travel 1.minute do
      assert_enqueued_emails 1 do
        post resend_invitation_api_v1_admin_team_member_url(member), headers: @headers, as: :json
      end
      assert_response :success
    end
    assert_nil TeamMembershipService.find_invited(old_token)
    assert_equal member, TeamMembershipService.find_invited(invitation_token_for(member))

    post resend_invitation_api_v1_admin_team_member_url(@staff), headers: @headers, as: :json
    assert_response :unprocessable_entity, "a member who already joined has nothing to resend"
  end

  test "changing a role signs the member out and is logged" do
    staff_headers = auth_headers_for(@staff)
    patch api_v1_admin_team_member_url(@staff), params: { team_member: { role: "owner" } }, headers: @headers, as: :json
    assert_response :success
    assert_equal "owner", @staff.reload.role

    get api_v1_me_url, headers: staff_headers, as: :json
    assert_response :unauthorized

    event = ActivityEvent.where(action: "team.role_changed").last
    assert_equal({ "role" => { "from" => "staff", "to" => "owner" } }, event.changes_made)
  end

  test "the only owner can't step down, but can once there is another owner" do
    patch api_v1_admin_team_member_url(@owner), params: { team_member: { role: "staff" } }, headers: @headers, as: :json
    assert_response :unprocessable_entity
    assert_match "must always have an owner", response.parsed_body["error"]
    assert_equal "owner", @owner.reload.role

    @staff.update!(role: "owner")
    patch api_v1_admin_team_member_url(@owner), params: { team_member: { role: "staff" } }, headers: @headers, as: :json
    assert_response :success
    assert_equal "staff", @owner.reload.role
  end

  test "removing a member keeps their account as a customer without admin access" do
    staff_headers = auth_headers_for(@staff)
    delete api_v1_admin_team_member_url(@staff), headers: @headers, as: :json
    assert_response :success

    assert_equal "customer", @staff.reload.role
    get api_v1_dashboard_url, headers: staff_headers, as: :json
    assert_response :unauthorized
    assert_equal "team.removed", ActivityEvent.last.action
  end

  test "an owner can't remove themselves" do
    delete api_v1_admin_team_member_url(@owner), headers: @headers, as: :json
    assert_response :unprocessable_entity
    assert_equal "owner", @owner.reload.role
  end

  test "customers are not team members" do
    patch api_v1_admin_team_member_url(@customer), params: { team_member: { role: "owner" } }, headers: @headers, as: :json
    assert_response :not_found
    assert_equal "customer", @customer.reload.role
  end
end
