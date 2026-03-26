require "test_helper"

class PaymentLogTest < ActiveSupport::TestCase
  test "requires event" do
    payment = create_payment
    log = PaymentLog.new(payment_request: payment, event: nil)
    assert_not log.valid?
    assert_includes log.errors[:event], "can't be blank"
  end

  test "rejects invalid event" do
    payment = create_payment
    log = PaymentLog.new(payment_request: payment, event: "invalid_event")
    assert_not log.valid?
    assert_includes log.errors[:event], "is not included in the list"
  end

  test "accepts all valid events" do
    payment = create_payment
    PaymentLog::EVENTS.each do |event|
      log = PaymentLog.new(payment_request: payment, event: event)
      assert log.valid?, "#{event} should be a valid event"
    end
  end

  test "belongs to a payment request" do
    payment = create_payment
    log = payment.payment_logs.create!(event: "created", message: "test")
    assert_equal payment, log.payment_request
  end
end
