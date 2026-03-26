require "test_helper"

class PaymentProcessorServiceTest < ActiveSupport::TestCase
  # ── Success ──

  test "marks payment as completed on gateway success" do
    payment = create_payment
    response = success_response

    DownstreamPaymentGateway.stub :process, response do
      PaymentProcessorService.new(payment).call
    end

    payment.reload
    assert payment.completed?
    assert_not_nil payment.processed_at
  end

  test "logs processing and completed events on success" do
    payment = create_payment
    response = success_response

    DownstreamPaymentGateway.stub :process, response do
      PaymentProcessorService.new(payment).call
    end

    events = payment.payment_logs.pluck(:event)
    assert_includes events, "processing"
    assert_includes events, "completed"
  end

  test "stores transaction_id in completed log metadata" do
    payment = create_payment
    response = success_response("txn_test123")

    DownstreamPaymentGateway.stub :process, response do
      PaymentProcessorService.new(payment).call
    end

    log = payment.payment_logs.find_by(event: "completed")
    assert_equal "txn_test123", log.metadata["transaction_id"]
  end

  # ── Retryable Failure ──

  test "marks payment as failed on retryable error" do
    payment = create_payment
    stub_retryable_error("Gateway timeout") do
      PaymentProcessorService.new(payment).call
    end

    payment.reload
    assert payment.failed?
    assert_equal 1, payment.retry_count
    assert_equal "Gateway timeout", payment.error_message
  end

  test "enqueues retry job on retryable error" do
    payment = create_payment
    stub_retryable_error("Gateway timeout") do
      assert_enqueued_with(job: PaymentProcessorJob) do
        PaymentProcessorService.new(payment).call
      end
    end
  end

  test "logs retried event on retryable failure" do
    payment = create_payment
    stub_retryable_error("Gateway timeout") do
      PaymentProcessorService.new(payment).call
    end

    events = payment.payment_logs.pluck(:event)
    assert_includes events, "retried"
  end

  # ── Retries Exhausted ──

  test "marks permanently failed when retries exhausted" do
    payment = create_payment(retry_count: 2, max_retries: 3)
    stub_retryable_error("Gateway timeout") do
      PaymentProcessorService.new(payment).call
    end

    payment.reload
    assert payment.failed?
    assert_equal 3, payment.retry_count
    assert_includes payment.error_message, "Max retries exhausted"
  end

  test "does NOT enqueue retry when retries exhausted" do
    payment = create_payment(retry_count: 2, max_retries: 3)
    stub_retryable_error("Gateway timeout") do
      assert_no_enqueued_jobs(only: PaymentProcessorJob) do
        PaymentProcessorService.new(payment).call
      end
    end
  end

  test "logs failed event with exhaustion message" do
    payment = create_payment(retry_count: 2, max_retries: 3)
    stub_retryable_error("Gateway timeout") do
      PaymentProcessorService.new(payment).call
    end

    log = payment.payment_logs.find_by(event: "failed")
    assert_includes log.message, "Permanently failed"
  end

  # ── Non-Retryable Failure ──

  test "marks failed immediately on non-retryable error" do
    payment = create_payment
    stub_non_retryable_error("Invalid card number") do
      PaymentProcessorService.new(payment).call
    end

    payment.reload
    assert payment.failed?
    assert_equal "Invalid card number", payment.error_message
  end

  test "does NOT enqueue retry on non-retryable error" do
    payment = create_payment
    stub_non_retryable_error("Invalid card number") do
      assert_no_enqueued_jobs(only: PaymentProcessorJob) do
        PaymentProcessorService.new(payment).call
      end
    end
  end

  test "logs non-retryable failure with retryable false" do
    payment = create_payment
    stub_non_retryable_error("Invalid card number") do
      PaymentProcessorService.new(payment).call
    end

    log = payment.payment_logs.find_by(event: "failed")
    assert_equal false, log.metadata["retryable"]
  end

  # ── Duplicate Processing Guard ──

  test "skips already completed payment" do
    payment = create_payment(status: :completed, processed_at: Time.current)
    log_count_before = PaymentLog.count

    PaymentProcessorService.new(payment).call

    assert_equal log_count_before, PaymentLog.count
  end

  test "skips cancelled payment" do
    payment = create_payment(status: :cancelled)
    log_count_before = PaymentLog.count

    PaymentProcessorService.new(payment).call

    assert_equal log_count_before, PaymentLog.count
  end

  # ── Unexpected Error ──

  test "handles unexpected errors gracefully" do
    payment = create_payment
    stub_unexpected_error("Something unexpected") do
      PaymentProcessorService.new(payment).call
    end

    payment.reload
    assert payment.failed?
    assert_includes payment.error_message, "Unexpected error"
  end

  private

  def success_response(txn_id = "txn_abc123")
    DownstreamPaymentGateway::GatewayResponse.new(
      success?: true, transaction_id: txn_id, error_code: nil, error_message: nil
    )
  end

  def stub_retryable_error(message, &block)
    raiser = proc { raise RetryableError, message }
    DownstreamPaymentGateway.stub :process, raiser, &block
  end

  def stub_non_retryable_error(message, &block)
    raiser = proc { raise NonRetryableError, message }
    DownstreamPaymentGateway.stub :process, raiser, &block
  end

  def stub_unexpected_error(message, &block)
    raiser = proc { raise StandardError, message }
    DownstreamPaymentGateway.stub :process, raiser, &block
  end
end
