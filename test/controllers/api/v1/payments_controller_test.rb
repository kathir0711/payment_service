require "test_helper"

class Api::V1::PaymentsControllerTest < ActionDispatch::IntegrationTest
  # ────────────────────────────────────────
  # POST /api/v1/payments
  # ────────────────────────────────────────

  test "create returns 202 accepted with valid params" do
    post api_v1_payments_url, params: valid_payment_params.to_json, headers: request_headers

    assert_response :accepted
    assert_equal "pending", json_response["payment"]["status"]
    assert_equal 1500.0, json_response["payment"]["amount"]
  end

  test "create persists a payment_request record" do
    assert_difference "PaymentRequest.count", 1 do
      post api_v1_payments_url, params: valid_payment_params.to_json, headers: request_headers
    end
  end

  test "create enqueues a PaymentProcessorJob" do
    assert_enqueued_with(job: PaymentProcessorJob) do
      post api_v1_payments_url, params: valid_payment_params.to_json, headers: request_headers
    end
  end

  test "create stores idempotency_key from header" do
    key = "my-unique-key-#{SecureRandom.hex(4)}"
    post api_v1_payments_url, params: valid_payment_params.to_json, headers: request_headers(idempotency_key: key)

    payment = PaymentRequest.last
    assert_equal key, payment.idempotency_key
  end

  test "create logs a created event" do
    post api_v1_payments_url, params: valid_payment_params.to_json, headers: request_headers

    payment = PaymentRequest.last
    assert_equal "created", payment.payment_logs.first.event
  end

  # ── Edge Case: Duplicate Request ──

  test "duplicate request returns 409 conflict" do
    key     = "dup-key-#{SecureRandom.hex(4)}"
    headers = request_headers(idempotency_key: key)

    post api_v1_payments_url, params: valid_payment_params.to_json, headers: headers
    assert_response :accepted

    post api_v1_payments_url, params: valid_payment_params.to_json, headers: headers
    assert_response :conflict
    assert_equal "Duplicate request", json_response["error"]
  end

  test "duplicate request does NOT create second record" do
    key     = "dup-key-#{SecureRandom.hex(4)}"
    headers = request_headers(idempotency_key: key)

    post api_v1_payments_url, params: valid_payment_params.to_json, headers: headers

    assert_no_difference "PaymentRequest.count" do
      post api_v1_payments_url, params: valid_payment_params.to_json, headers: headers
    end
  end

  test "duplicate request does NOT enqueue second job" do
    key     = "dup-key-#{SecureRandom.hex(4)}"
    headers = request_headers(idempotency_key: key)

    post api_v1_payments_url, params: valid_payment_params.to_json, headers: headers

    assert_no_enqueued_jobs(only: PaymentProcessorJob) do
      post api_v1_payments_url, params: valid_payment_params.to_json, headers: headers
    end
  end

  # ── Edge Case: Missing Idempotency Key ──

  test "missing idempotency key returns 400" do
    post api_v1_payments_url,
         params:  valid_payment_params.to_json,
         headers: { "Content-Type" => "application/json" }

    assert_response :bad_request
    assert_equal "Missing Idempotency-Key", json_response["error"]
  end

  # ── Edge Case: Invalid Params ──

  test "negative amount returns 400" do
    params = { payment: { amount: -100, currency: "INR", customer_email: "a@b.com" } }
    post api_v1_payments_url, params: params.to_json, headers: request_headers

    assert_response :bad_request
    assert_includes json_response["details"].to_s, "Amount must be greater than 0"
  end

  test "missing email returns 400" do
    params = { payment: { amount: 100, currency: "INR", customer_email: "" } }
    post api_v1_payments_url, params: params.to_json, headers: request_headers

    assert_response :bad_request
  end

  test "invalid currency returns 400" do
    params = { payment: { amount: 100, currency: "BTC", customer_email: "a@b.com" } }
    post api_v1_payments_url, params: params.to_json, headers: request_headers

    assert_response :bad_request
  end

  test "invalid email format returns 400" do
    params = { payment: { amount: 100, currency: "INR", customer_email: "not-an-email" } }
    post api_v1_payments_url, params: params.to_json, headers: request_headers

    assert_response :bad_request
  end

  # ────────────────────────────────────────
  # GET /api/v1/payments/:id
  # ────────────────────────────────────────

  test "show returns 200 with payment details and logs" do
    payment = create_payment
    payment.log_event!("created", message: "Payment created")

    get api_v1_payment_url(payment)

    assert_response :ok
    assert_equal payment.id, json_response["payment"]["id"]
    assert_equal "pending", json_response["payment"]["status"]
    assert_kind_of Array, json_response["logs"]
    assert_equal "created", json_response["logs"].first["event"]
  end

  test "show returns 404 for non-existent payment" do
    get api_v1_payment_url(id: "non-existent-uuid")

    assert_response :not_found
  end

  # ────────────────────────────────────────
  # PATCH /api/v1/payments/:id/cancel
  # ────────────────────────────────────────

  test "cancel pending payment returns 200" do
    payment = create_payment(status: :pending)

    patch cancel_api_v1_payment_url(payment)

    assert_response :ok
    assert_equal "cancelled", json_response["payment"]["status"]

    payment.reload
    assert payment.cancelled?
  end

  test "cancel logs cancellation event" do
    payment = create_payment(status: :pending)

    patch cancel_api_v1_payment_url(payment)

    log = payment.payment_logs.find_by(event: "cancelled")
    assert_not_nil log
    assert_includes log.message, "cancelled by user"
  end

  test "cancel processing payment returns 200" do
    payment = create_payment(status: :processing)

    patch cancel_api_v1_payment_url(payment)

    assert_response :ok
    payment.reload
    assert payment.cancelled?
  end

  test "cancel completed payment returns 409 conflict" do
    payment = create_payment(status: :completed, processed_at: Time.current)

    patch cancel_api_v1_payment_url(payment)

    assert_response :conflict
    assert_equal "Cannot cancel payment", json_response["error"]
  end

  test "cancel failed payment returns 409 conflict" do
    payment = create_payment(status: :failed, error_message: "gateway error")

    patch cancel_api_v1_payment_url(payment)

    assert_response :conflict
  end

  test "cancel already cancelled payment returns 409 conflict" do
    payment = create_payment(status: :cancelled)

    patch cancel_api_v1_payment_url(payment)

    assert_response :conflict
  end

  test "cancel non-existent payment returns 404" do
    patch cancel_api_v1_payment_url(id: "non-existent-uuid")

    assert_response :not_found
  end

  private

  def request_headers(idempotency_key: SecureRandom.uuid)
    {
      "Content-Type"    => "application/json",
      "Idempotency-Key" => idempotency_key
    }
  end
end
