class PaymentProcessorJob < ApplicationJob
  queue_as :payments

  # Disable Sidekiq's built-in retry — we handle retries manually
  # with exponential backoff in PaymentProcessorService
  sidekiq_options retry: 0

  def perform(payment_request_id)
    payment_request = PaymentRequest.find_by(id: payment_request_id)

    unless payment_request
      Rails.logger.error("[PaymentProcessorJob] Payment request #{payment_request_id} not found — skipping")
      return
    end

    # terminal_status? covers both completed and cancelled
    if payment_request.terminal_status?
      Rails.logger.info("[PaymentProcessorJob] Payment #{payment_request_id} already #{payment_request.status} — skipping")
      return
    end

    Rails.logger.info("[PaymentProcessorJob] Processing payment #{payment_request_id} (attempt #{payment_request.retry_count + 1})")

    PaymentProcessorService.new(payment_request).call
  end
end
