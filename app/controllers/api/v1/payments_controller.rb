class Api::V1::PaymentsController < ApplicationController
  before_action :validate_idempotency_key, :check_duplicate_idempotency, only: :create
  before_action :set_payment, only: %i[show cancel]

  def create
    payment = PaymentRequest.new(payment_params.merge(idempotency_key: idempotency_key))
    return render_validation_errors(payment) unless payment.valid?

    insert_payment_and_enqueue(payment)

  rescue ActiveRecord::RecordNotUnique
    handle_race_condition_render_msg
  rescue StandardError => e
    handle_error_message(e)
  end

  # GET /api/v1/payments/:id
  def show
    render_success(payment: serialize(@payment), logs: serialize_logs(@payment))
  end

  # PATCH /api/v1/payments/:id/cancel
  def cancel
    return render_cannot_cancel unless @payment.can_cancel?

    @payment.with_lock do
      @payment.reload
      return render_cannot_cancel("Payment status changed to #{@payment.status} during cancellation") unless @payment.can_cancel?

      @payment.update!(status: :cancelled)
      @payment.log_event!("cancelled", message: "Payment cancelled by user",
                          metadata:             { cancelled_from_status: @payment.status_before_last_save })
    end

    Rails.logger.info("[PaymentsController] Payment #{@payment.id} cancelled")
    render_success(message: "Payment cancelled successfully", payment: serialize(@payment))
  rescue ActiveRecord::StaleObjectError
    render_conflict("Conflict", message: "Payment was modified by another process. Please retry.")
  end

  private

  def set_payment
    @payment = PaymentRequest.find_by(id: params[:id])
    return if @payment.present?
    render_not_found("Payment")
  end

  def validate_idempotency_key
    return if idempotency_key.present?
    render_error("Missing Idempotency-Key", message: "Idempotency-Key header is required for payment creation")
  end

  def check_duplicate_idempotency
    check_existing_record = IdempotencyChecker.call(idempotency_key)
    return render_conflict("Duplicate request",
                           message: "A payment with this idempotency key already exists",
                           payment: serialize(check_existing_record.existing_record)) if check_existing_record.duplicate?
  end

  def insert_payment_and_enqueue(payment)
    ActiveRecord::Base.transaction do
      payment.save!
      payment.log_event!("created",
                         message:  "Payment request created",
                         metadata: { idempotency_key: idempotency_key })
    end

    # Enqueue AFTER transaction commits — ensures DB record exists before job runs
    PaymentProcessorJob.perform_later(payment.id)
    Rails.logger.info("[PaymentsController] Payment #{payment.id} created and enqueued")

    render_success({ message: "Payment request accepted for processing", payment: serialize(payment) },
                   status: :accepted)
  end

  def payment_params
    params.require(:payment).permit(:amount, :currency, :customer_email, :description)
  end

  def idempotency_key
    request.headers["Idempotency-Key"] || params[:idempotency_key]
  end

  def serialize(payment)
    {
      id:              payment.id,
      idempotency_key: payment.idempotency_key,
      amount:          payment.amount.to_f,
      currency:        payment.currency,
      customer_email:  payment.customer_email,
      description:     payment.description,
      status:          payment.status,
      retry_count:     payment.retry_count,
      error_message:   payment.error_message,
      processed_at:    payment.processed_at&.iso8601,
      created_at:      payment.created_at.iso8601,
      updated_at:      payment.updated_at.iso8601
    }
  end

  def serialize_logs(payment)
    payment.payment_logs.order(created_at: :asc).map do |log|
      {
        event:     log.event,
        message:   log.message,
        metadata:  log.metadata,
        timestamp: log.created_at.iso8601
      }
    end
  end

  def render_cannot_cancel(detail = nil)
    message = detail || "Payment is already #{@payment.status} and cannot be cancelled"
    @payment.log_event!("cancellation_rejected", message: "Cannot cancel payment in #{@payment.status} status") unless detail
    render_conflict("Cannot cancel payment", message: message, payment: serialize(@payment))
  end

  def handle_error_message(error_message)
    Rails.logger.error("[PaymentsController] Unexpected error: #{error_message.class} - #{error_message.message}")

    render_error("Internal server error",
                 message: "Something went wrong. Please try again.",
                 status:  :internal_server_error)
  end

  def handle_race_condition_render_msg
    payment_request = PaymentRequest.find_by!(idempotency_key: idempotency_key)
    render_conflict("Duplicate request (race condition caught)", payment: serialize(payment_request))
  end

end

