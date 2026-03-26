class PaymentProcessorService
  attr_reader :payment_request

  def initialize(payment_request)
    @payment_request = payment_request
  end

  def call
    payment_request.reload
    return if payment_request.terminal_status?

    process_payment
  rescue NonRetryableError => e
    handle_non_retryable_failure(e)
  rescue RetryableError => e
    handle_retryable_failure(e)
  rescue ActiveRecord::StaleObjectError
    # Optimistic lock conflict — another process updated this record
    Rails.logger.warn("[PaymentProcessor] Stale object for payment #{payment_request.id}, re-fetching")
    @payment_request = PaymentRequest.find(payment_request.id)
    retry
  rescue StandardError => e
    handle_unexpected_error(e)
  end

  private

  def process_payment
    transition_to_processing!
    response = DownstreamPaymentGateway.process(payment_request)
    mark_completed!(response)
  end

  def transition_to_processing!
    payment_request.with_lock do
      payment_request.reload
      return if payment_request.terminal_status? || payment_request.cancelled?

      payment_request.update!(status: :processing)
      payment_request.log_event!("processing",
                                 message:  "Payment processing started",
                                 metadata: { attempt: payment_request.retry_count + 1 })
    end
  end

  def mark_completed!(response)
    payment_request.with_lock do
      payment_request.reload
      return if payment_request.cancelled?

      payment_request.update!(
        status:        :completed,
        processed_at:  Time.current,
        error_message: nil
      )
      payment_request.log_event!("completed",
                                 message:  "Payment processed successfully",
                                 metadata: { transaction_id: response.transaction_id })
    end

    Rails.logger.info("[PaymentProcessor] Payment #{payment_request.id} completed: #{response.transaction_id}")
  end

  def handle_retryable_failure(error)
    payment_request.with_lock do
      payment_request.reload
      new_retry_count = payment_request.retry_count + 1

      if new_retry_count >= payment_request.max_retries
        # Exhausted all retries — mark as permanently failed
        payment_request.update!(
          status:        :failed,
          retry_count:   new_retry_count,
          error_message: "Max retries exhausted. Last error: #{error.message}"
        )
        payment_request.log_event!("failed",
                                   message:  "Permanently failed after #{new_retry_count} attempts",
                                   metadata: { error: error.message })

        Rails.logger.error("[PaymentProcessor] Payment #{payment_request.id} permanently failed: #{error.message}")
      else
        # Mark as failed but eligible for retry
        payment_request.update!(
          status:        :failed,
          retry_count:   new_retry_count,
          error_message: error.message
        )
        payment_request.log_event!("retried",
                                   message:  "Attempt #{new_retry_count} failed, will retry",
                                   metadata: { error: error.message, next_attempt: new_retry_count + 1 })

        Rails.logger.warn("[PaymentProcessor] Payment #{payment_request.id} failed (attempt #{new_retry_count}), scheduling retry")

        # Re-enqueue with exponential backoff
        delay = (2 ** new_retry_count) * 5 # 10s, 20s, 40s
        PaymentProcessorJob.set(wait: delay.seconds).perform_later(payment_request.id)
      end
    end
  end

  def handle_non_retryable_failure(error)
    payment_request.with_lock do
      payment_request.reload
      payment_request.update!(
        status:        :failed,
        retry_count:   payment_request.retry_count + 1,
        error_message: error.message
      )
      payment_request.log_event!("failed",
                                 message:  "Non-retryable failure: #{error.message}",
                                 metadata: { error_class: error.class.name, retryable: false })
    end

    Rails.logger.error("[PaymentProcessor] Payment #{payment_request.id} non-retryable failure: #{error.message}")
  end

  def handle_unexpected_error(error)
    Rails.logger.error("[PaymentProcessor] Unexpected error for #{payment_request.id}: #{error.class} - #{error.message}")
    Rails.logger.error(error.backtrace&.first(10)&.join("\n"))

    payment_request.with_lock do
      payment_request.reload
      payment_request.update!(
        status:        :failed,
        error_message: "Unexpected error: #{error.message}"
      )
      payment_request.log_event!("failed",
                                 message:  "Unexpected error occurred",
                                 metadata: { error_class: error.class.name, error: error.message })
    end
  end
end
