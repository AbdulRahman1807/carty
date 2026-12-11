require "test_helper"

class Api::V1::TeamInvitationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @owner = users(:admin)
    @member = TeamMembershipService.invite!(store: organizations(:default), by: @owner, email: "ravi@example.com", role: "staff", name: "Ravi")
    @token = @member.generate_token_for(:team_invitation)
  end

  def accept(token: @token, password: "a-strong-password", confirmation: password, name: nil)
    patch api_v1_team_invitation_url(token), params: { password: password, password_confirmation: confirmation, name: name }, as: :json
  end

  test "shows who the invitation is for" do
    get api_v1_team_invitation_url(@token), as: :json
    assert_response :success
    assert_equal({ "email_address" => "ravi@example.com", "name" => "Ravi", "role" => "staff", "store_name" => organizations(:default).name },
                 response.parsed_body["data"])
  end

  test "accepting sets the password, verifies the email and lets the member sign in" do
    accept(name: "Ravi Kumar")
    assert_response :success

    @member.reload
    assert_not @member.invitation_pending?
    assert @member.email_verified?
    assert_equal "Ravi Kumar", @member.name
    assert @member.authenticate("a-strong-password")
    assert_equal "team.invitation_accepted", ActivityEvent.last.action

    post api_v1_login_url, params: { email_address: "ravi@example.com", password: "a-strong-password" }, as: :json
    assert_response :success
  end

  test "an invitation link works only once" do
    accept
    assert_response :success

    accept(password: "another-password")
    assert_response :not_found
    assert @member.reload.authenticate("a-strong-password")
  end

  test "a bad password is refused and the link keeps working" do
    accept(password: "short", confirmation: "short")
    assert_response :unprocessable_entity
    assert @member.reload.invitation_pending?

    accept
    assert_response :success
  end

  test "accepting without a password is refused, and the invitation stays open" do
    ["", "   ", nil].each do |password|
      accept(password: password)
      assert_response :unprocessable_entity, password.inspect
      assert_equal "Choose a password", response.parsed_body["error"]
    end

    @member.reload
    assert @member.invitation_pending?
    assert_not @member.email_verified?
    accept
    assert_response :success, "the link still works"
  end

  test "expired, tampered and withdrawn links don't work" do
    travel User::INVITATION_TTL + 1.minute do
      get api_v1_team_invitation_url(@token), as: :json
      assert_response :not_found
    end

    get api_v1_team_invitation_url("#{@token}x"), as: :json
    assert_response :not_found

    TeamMembershipService.remove!(member: @member, by: @owner)
    accept
    assert_response :not_found
    assert_equal "customer", @member.reload.role
  end

  test "a password reset also completes a pending invitation" do
    reset_token = @member.generate_token_for(:password_reset)
    patch api_v1_password_url(reset_token), params: { password: "reset-password-1", password_confirmation: "reset-password-1" }, as: :json
    assert_response :success

    assert_not @member.reload.invitation_pending?
    assert @member.email_verified?
  end
end
