require "test_helper"

class IdempotencyCheckerTest < ActiveSupport::TestCase
  test "returns not duplicate for new key" do
    result = IdempotencyChecker.call("brand-new-key")
    assert_not result.duplicate?
    assert_nil result.existing_record
  end

  test "returns duplicate when key already exists" do
    existing = create_payment(idempotency_key: "existing-key")

    result = IdempotencyChecker.call("existing-key")
    assert result.duplicate?
    assert_equal existing, result.existing_record
  end

  test "logs duplicate_rejected event on duplicate" do
    existing = create_payment(idempotency_key: "dup-key")

    assert_difference "PaymentLog.count", 1 do
      IdempotencyChecker.call("dup-key")
    end

    log = existing.payment_logs.last
    assert_equal "duplicate_rejected", log.event
    assert_equal "Duplicate request rejected", log.message
  end
end
