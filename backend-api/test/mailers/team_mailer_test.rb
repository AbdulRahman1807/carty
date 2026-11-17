require "test_helper"

class TeamMailerTest < ActionMailer::TestCase
  test "the invitation names the inviter, explains the role and links to set a password" do
    owner = users(:admin)
    member = TeamMembershipService.invite!(store: organizations(:default), by: owner, email: "neha@example.com", role: "staff")
    mail = TeamMailer.invitation(member, invited_by: owner)

    assert_equal ["neha@example.com"], mail.to
    assert_equal [owner.email_address], mail.reply_to
    assert_equal "Carty Admin invited you to the Carty team", mail.subject

    assert_includes mail.html_part.body.to_s, "as <strong>staff</strong>"
    assert_includes mail.text_part.body.to_s, "as staff"
    [mail.html_part.body.to_s, mail.text_part.body.to_s].each do |body|
      assert_includes body, "products, categories, collections, the online store"
      assert_includes body, "7 days"
      link = body[%r{/accept-invite/([^"\s<]+)}, 1]
      assert_match(/\A[A-Za-z0-9%._~-]+\z/, link, "the token must be safe in a URL path")
      assert_equal member, TeamMembershipService.find_invited(CGI.unescape(link))
    end
  end
end
