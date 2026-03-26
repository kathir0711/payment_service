require "test_helper"

class PaymentRequestTest < ActiveSupport::TestCase
  # ── Validations ──

  test "valid payment request" do
    payment = build_payment
    assert payment.valid?
  end

  test "requires idempotency_key" do
    payment = build_payment(idempotency_key: nil)
    assert_not payment.valid?
    assert_includes payment.errors[:idempotency_key], "can't be blank"
  end

  test "enforces unique idempotency_key" do
    create_payment(idempotency_key: "key-123")
    duplicate = build_payment(idempotency_key: "key-123")
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:idempotency_key], "has already been taken"
  end

  test "requires positive amount" do
    payment = build_payment(amount: -100)
    assert_not payment.valid?
    assert_includes payment.errors[:amount], "must be greater than 0"
  end

  test "requires amount to be present" do
    payment = build_payment(amount: nil)
    assert_not payment.valid?
  end

  test "rejects invalid currency" do
    payment = build_payment(currency: "BTC")
    assert_not payment.valid?
    assert_includes payment.errors[:currency], "is not included in the list"
  end

  test "accepts valid currencies" do
    %w[INR USD EUR GBP].each do |currency|
      payment = build_payment(currency: currency)
      assert payment.valid?, "#{currency} should be valid"
    end
  end

  test "rejects invalid email format" do
    payment = build_payment(customer_email: "invalid-email")
    assert_not payment.valid?
  end

  test "accepts valid email" do
    payment = build_payment(customer_email: "kathir@example.com")
    assert payment.valid?
  end

  # ── Enums ──

  test "defines correct status values" do
    expected = { "pending" => 0, "processing" => 1, "completed" => 2, "failed" => 3, "cancelled" => 4 }
    assert_equal expected, PaymentRequest.statuses
  end

  # ── #can_cancel? ──

  test "can_cancel? returns true for pending" do
    payment = build_payment(status: :pending)
    assert payment.can_cancel?
  end

  test "can_cancel? returns true for processing" do
    payment = build_payment(status: :processing)
    assert payment.can_cancel?
  end

  test "can_cancel? returns false for completed" do
    payment = build_payment(status: :completed)
    assert_not payment.can_cancel?
  end

  test "can_cancel? returns false for failed" do
    payment = build_payment(status: :failed)
    assert_not payment.can_cancel?
  end

  test "can_cancel? returns false for cancelled" do
    payment = build_payment(status: :cancelled)
    assert_not payment.can_cancel?
  end

  # ── #terminal_status? ──

  test "terminal_status? returns true for completed" do
    assert build_payment(status: :completed).terminal_status?
  end

  test "terminal_status? returns true for cancelled" do
    assert build_payment(status: :cancelled).terminal_status?
  end

  test "terminal_status? returns false for pending" do
    assert_not build_payment(status: :pending).terminal_status?
  end

  test "terminal_status? returns false for processing" do
    assert_not build_payment(status: :processing).terminal_status?
  end

  # ── #retryable? ──

  test "retryable? when failed with retries remaining" do
    payment = build_payment(status: :failed, retry_count: 1, max_retries: 3)
    assert payment.retryable?
  end

  test "retryable? false when retries exhausted" do
    payment = build_payment(status: :failed, retry_count: 3, max_retries: 3)
    assert_not payment.retryable?
  end

  test "retryable? false when not failed" do
    payment = build_payment(status: :pending, retry_count: 0)
    assert_not payment.retryable?
  end

  # ── #log_event! ──

  test "log_event creates a payment log entry" do
    payment = create_payment

    assert_difference "PaymentLog.count", 1 do
      payment.log_event!("created", message: "Test log", metadata: { key: "value" })
    end

    log = payment.payment_logs.last
    assert_equal "created", log.event
    assert_equal "Test log", log.message
    assert_equal({ "key" => "value" }, log.metadata)
  end

  # ── Scopes ──

  test "stuck_processing scope returns payments processing > 10 minutes" do
    stuck = create_payment(status: :processing)
    stuck.update_column(:updated_at, 15.minutes.ago)

    recent = create_payment(status: :processing)
    recent.update_column(:updated_at, 2.minutes.ago)

    assert_includes PaymentRequest.stuck_processing, stuck
    assert_not_includes PaymentRequest.stuck_processing, recent
  end

  test "retryable scope returns failed payments with retries remaining" do
    retryable = create_payment(status: :failed, retry_count: 1, max_retries: 3)
    exhausted = create_payment(status: :failed, retry_count: 3, max_retries: 3)

    assert_includes PaymentRequest.retryable, retryable
    assert_not_includes PaymentRequest.retryable, exhausted
  end

  private

  def build_payment(attrs = {})
    defaults = {
      idempotency_key: SecureRandom.uuid,
      amount:          500.00,
      currency:        "INR",
      customer_email:  "kathir@example.com",
      description:     "Test"
    }
    PaymentRequest.new(defaults.merge(attrs))
  end
end
