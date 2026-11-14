require "test_helper"

class ActivityEventTest < ActiveSupport::TestCase
  setup do
    @owner = users(:admin)
  end

  test "records who did it, copied at the time, and the request it came from" do
    Current.request_ip = "203.0.113.9"
    Current.request_id = "req-123"
    event = ActivityEvent.record!(action: "store.published", actor: @owner, subject: organizations(:default))

    assert_equal [@owner.name, @owner.email_address, "owner"], [event.actor_name, event.actor_email, event.actor_role]
    assert_equal organizations(:default).name, event.subject_label
    assert_equal ["203.0.113.9", "req-123"], [event.ip_address, event.request_id]
    assert_equal "Published the store", event.description
  ensure
    Current.reset
  end

  test "entries can't be changed or deleted" do
    event = ActivityEvent.record!(action: "store.published", actor: @owner)
    assert_raises(ActiveRecord::ReadOnlyRecord) { event.update!(action: "store.unpublished") }
    assert_raises(ActiveRecord::ReadOnlyRecord) { event.destroy }
  end

  test "unknown actions are rejected" do
    assert_raises(ActiveRecord::RecordInvalid) { ActivityEvent.record!(action: "made.up", actor: @owner) }
  end

  test "diff lists changed fields by path, treating blank and missing as the same" do
    before = { "name" => "Carty", "business_settings" => { "gst_state" => "Karnataka", "invoice_prefix" => "" }, "nav" => [1] }
    after = { "name" => "Carty", "business_settings" => { "gst_state" => "Kerala", "credit_note_prefix" => "CN" }, "nav" => [1, 2] }

    assert_equal(
      {
        "business_settings.credit_note_prefix" => { "from" => nil, "to" => "CN" },
        "business_settings.gst_state" => { "from" => "Karnataka", "to" => "Kerala" },
        "nav" => { "from" => [1], "to" => [1, 2] },
      },
      ActivityEvent.diff(before, after)
    )
  end
end
