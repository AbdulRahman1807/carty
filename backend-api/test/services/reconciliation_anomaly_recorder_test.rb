# frozen_string_literal: true

require "test_helper"

class ReconciliationAnomalyRecorderTest < ActiveSupport::TestCase
  test "a failure to record an anomaly is reported, not raised" do
    ReconciliationAnomaly.stub(:create!, ->(*) { raise ActiveRecord::StatementInvalid, "disk full" }) do
      assert_error_reported(ActiveRecord::StatementInvalid) do
        assert_nil ReconciliationAnomalyRecorder.record!(gateway_refund_id: "rfnd_1", anomaly_type: "duplicate")
      end
    end
  end
end
