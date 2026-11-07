# test/models/payment_audit_scope_test.rb
# frozen_string_literal: true

require "test_helper"

class PaymentAuditScopeTest < ActiveSupport::TestCase
  setup do
    @order = orders(:one) rescue Order.first
  end

  test "Payment scopes filter correctly without ArgumentError" do
    # Scope 1: eligible_for_active_refund_audit
    active_sql = Payment.eligible_for_active_refund_audit.to_sql
    assert active_sql.include?("completed")
    assert_match(/financial_discrepancy.*false/i, active_sql)

    # Scope 2: eligible_for_settled_refund_audit
    settled_sql = Payment.eligible_for_settled_refund_audit.to_sql
    assert settled_sql.include?("refunded")

    # Scope 3: requiring_operator_review
    review_sql = Payment.requiring_operator_review.to_sql
    assert_match(/financial_discrepancy.*TRUE/i, review_sql)
    assert_match(/requires_manual_review.*TRUE/i, review_sql)

    # Scope 4: aged_with_unresolved_operations
    aged_sql = Payment.aged_with_unresolved_operations.to_sql
    assert aged_sql.include?("refund_operations")
  end

  test "RefundOperation scopes filter correctly" do
    claimable_sql = RefundOperation.claimable_for_reconciliation.to_sql
    assert claimable_sql.include?("claim_expires_at IS NULL")

    manual_sql = RefundOperation.requiring_manual_review.to_sql
    assert_match(/requires_manual_review.*true/i, manual_sql)

    discrepancy_sql = RefundOperation.with_financial_discrepancy.to_sql
    assert_match(/financial_discrepancy.*true/i, discrepancy_sql)
  end
end
