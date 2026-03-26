require "test_helper"

class PaymentProcessorJobTest < ActiveSupport::TestCase
  test "enqueues in the payments queue" do
    payment = create_payment

    assert_enqueued_with(job: PaymentProcessorJob, queue: "payments") do
      PaymentProcessorJob.perform_later(payment.id)
    end
  end

  test "does not raise for non-existent payment_id" do
    assert_nothing_raised do
      PaymentProcessorJob.perform_now("non-existent-uuid")
    end
  end

  test "skips already completed payment" do
    payment = create_payment(status: :completed, processed_at: Time.current)

    # Should not call the service at all — no logs created
    log_count_before = PaymentLog.count
    PaymentProcessorJob.perform_now(payment.id)
    assert_equal log_count_before, PaymentLog.count
  end

  test "skips cancelled payment" do
    payment = create_payment(status: :cancelled)

    log_count_before = PaymentLog.count
    PaymentProcessorJob.perform_now(payment.id)
    assert_equal log_count_before, PaymentLog.count
  end
end
