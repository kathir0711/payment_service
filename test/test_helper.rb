ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"

# Force test adapter for ActiveJob in tests
Rails.application.config.active_job.queue_adapter = :test

class ActiveSupport::TestCase
  parallelize(workers: :number_of_processors)

  include ActiveJob::TestHelper

  private

  # Creates a payment following valid state transitions.
  # If a terminal status is requested, walks through the valid path to reach it.
  def create_payment(attrs = {})
    target_status = attrs.delete(:status)&.to_s
    defaults = {
      idempotency_key: SecureRandom.uuid,
      amount: 500.00,
      currency: "INR",
      customer_email: "kathir@example.com",
      description: "Test payment"
    }

    payment = PaymentRequest.create!(defaults.merge(attrs.except(:processed_at, :error_message)))

    if target_status && target_status != "pending"
      transition_to!(payment, target_status, attrs)
    end

    payment
  end

  # Walk through valid state transitions to reach the target status
  def transition_to!(payment, target, attrs = {})
    case target
    when "processing"
      payment.update!(status: :processing)
    when "completed"
      payment.update!(status: :processing)
      payment.update!(status: :completed, processed_at: attrs[:processed_at] || Time.current)
    when "failed"
      payment.update!(status: :processing)
      payment.update!(
        status: :failed,
        error_message: attrs[:error_message] || "Test failure",
        retry_count: attrs[:retry_count] || 0,
        max_retries: attrs[:max_retries] || 3
      )
    when "cancelled"
      payment.update!(status: :cancelled)
    end
  end

  def valid_payment_params
    {
      payment: {
        amount: 1500.00,
        currency: "INR",
        customer_email: "kathir@example.com",
        description: "Order #12345"
      }
    }
  end

  def json_response
    JSON.parse(response.body)
  end
end
