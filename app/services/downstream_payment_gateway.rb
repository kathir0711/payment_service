# Simulates an external payment gateway (e.g., Razorpay, Stripe)
# In production, this would make actual HTTP calls to a payment provider.
class DownstreamPaymentGateway
  FAILURE_RATE = 0.3 # 30% failure rate to simulate real-world flakiness
  TIMEOUT_RATE = 0.1 # 10% chance of slow response

  GatewayResponse = Struct.new(:success?, :transaction_id, :error_code, :error_message, keyword_init: true)

  def self.process(payment_request)
    # Simulate network latency (200ms - 2s)
    sleep(rand(0.2..2.0))

    # Simulate timeout scenario
    if rand < TIMEOUT_RATE
      raise RetryableError, "Gateway timeout: request took too long"
    end

    # Simulate downstream failures
    if rand < FAILURE_RATE
      error = random_error
      if error[:retryable]
        raise RetryableError, error[:message]
      else
        raise NonRetryableError, error[:message]
      end
    end

    # Success response
    GatewayResponse.new(
      success?:       true,
      transaction_id: "txn_#{SecureRandom.hex(12)}",
      error_code:     nil,
      error_message:  nil
    )
  end

  def self.random_error
    errors = [
      { message: "Gateway timeout", retryable: true },
      { message: "Service temporarily unavailable (503)", retryable: true },
      { message: "Connection reset by peer", retryable: true },
      { message: "Invalid card number", retryable: false },
      { message: "Insufficient funds", retryable: false },
      { message: "Card expired", retryable: false }
    ]
    errors.sample
  end
end
