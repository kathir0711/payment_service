# Payment Processing Service

A robust Rails API service that accepts payment requests, processes them asynchronously via background jobs, and handles real-world edge cases like duplicate requests, retries, failures, and concurrency.

## Tech Stack

- **Ruby** 3.3.5
- **Rails** 7.2.1 (API-only mode)
- **PostgreSQL** (with UUID primary keys, DB-level constraints)
- **Sidekiq** + Redis (background job processing)
- **Minitest** (73 tests, 149 assertions, 0 failures)

## Architecture Overview

```
Client Request
     │
     ▼
┌──────────────────────────────┐
│  POST /api/v1/payments       │
│  ● Validates params          │
│  ● Checks idempotency key   │  → 409 if duplicate
│  ● Creates record (pending)  │
│  ● Enqueues background job   │
│  ● Returns 202 Accepted      │
└──────────────────────────────┘
     │
     ▼
┌──────────────────────────────┐
│  PaymentProcessorJob         │  (Sidekiq)
│  ● Acquires DB lock          │
│  ● Checks cancellation       │
│  ● Calls downstream gateway  │  (simulated)
│  ● Updates status             │
│  ● Retries with exp. backoff │
└──────────────────────────────┘
```

## Setup

```bash
# Clone and install
git clone <repo-url>
cd payment_service
bundle install

# Database
rails db:create db:migrate

# Start Redis (required for Sidekiq)
redis-server

# Start Rails server
rails s

# Start Sidekiq (separate terminal)
bundle exec sidekiq
```

## API Endpoints

### 1. Create Payment — `POST /api/v1/payments`

**Headers:** `Idempotency-Key: <unique-key>` (required)

```bash
curl -X POST http://localhost:3000/api/v1/payments \
  -H "Content-Type: application/json" \
  -H "Idempotency-Key: order-12345-attempt-1" \
  -d '{
    "payment": {
      "amount": 500.00,
      "currency": "INR",
      "customer_email": "kathir@example.com",
      "description": "Order #12345"
    }
  }'
```

**Response:** `202 Accepted`
```json
{
  "message": "Payment request accepted for processing",
  "payment": {
    "id": "uuid",
    "status": "pending",
    "amount": 500.0,
    "currency": "INR"
  }
}
```

### 2. Check Status — `GET /api/v1/payments/:id`

```bash
curl http://localhost:3000/api/v1/payments/<payment-id>
```

**Response:** `200 OK` — Returns payment details + full audit log.

### 3. Cancel Payment — `PATCH /api/v1/payments/:id/cancel`

```bash
curl -X PATCH http://localhost:3000/api/v1/payments/<payment-id>/cancel
```

**Response:** `200 OK` or `409 Conflict` (if already completed/failed).

## HTTP Status Codes

| Code | Meaning |
|------|---------|
| `201` | Payment created successfully |
| `202` | Payment accepted for async processing |
| `400` | Bad request (validation errors, missing idempotency key) |
| `404` | Payment not found |
| `409` | Conflict (duplicate request, cannot cancel) |
| `500` | Internal server error |

## Database Design

### `payment_requests`

| Column | Type | Notes |
|--------|------|-------|
| id | UUID | Primary key |
| idempotency_key | string | **UNIQUE INDEX** — prevents duplicates |
| amount | decimal(12,2) | DB CHECK constraint: amount > 0 |
| currency | string | Validated: INR, USD, EUR, GBP |
| customer_email | string | Validated with regex |
| status | integer (enum) | pending → processing → completed/failed/cancelled |
| retry_count | integer | Tracks retry attempts |
| max_retries | integer | Default: 3 |
| error_message | text | Last error details |
| processed_at | datetime | Set on completion |
| lock_version | integer | Optimistic locking |

### `payment_logs` (Audit Trail)

| Column | Type | Notes |
|--------|------|-------|
| id | UUID | Primary key |
| payment_request_id | UUID FK | References payment_requests |
| event | string | created, processing, completed, failed, cancelled, retried, duplicate_rejected |
| message | text | Human-readable description |
| metadata | jsonb | Structured data (transaction_id, error details) |

## Edge Cases Handled

### 1. Duplicate Requests
- **Mechanism:** `Idempotency-Key` header with unique DB index
- **Behavior:** Second request returns `409 Conflict` with the existing record
- **Race condition:** `ActiveRecord::RecordNotUnique` caught at DB level even if app-level check passes

### 2. Retry Logic Without Duplication
- **Mechanism:** Application-managed retries with exponential backoff (10s, 20s, 40s)
- **Guard:** Status check before processing — skips if already completed/cancelled
- **Tracking:** `retry_count` prevents infinite retries (max 3 attempts)

### 3. Downstream Failure Handling
- **Retryable errors** (timeout, 503): Increment retry count, re-enqueue with backoff
- **Non-retryable errors** (invalid card, insufficient funds): Mark as permanently failed, no retry
- **Custom error classes:** `RetryableError` vs `NonRetryableError`

### 4. Concurrency / Race Conditions
- **Pessimistic locking:** `with_lock` (SELECT FOR UPDATE) on status transitions
- **Optimistic locking:** `lock_version` column prevents stale updates
- **Double-check pattern:** Re-check status after acquiring lock

### 5. Cancellation Handling
- **Allowed:** Only from `pending` or `processing` status
- **Rejected:** Returns `409` for completed/failed/cancelled
- **Job safety:** Background job checks cancellation before processing and after acquiring lock

### 6. Slow Processing
- **Scope:** `stuck_processing` identifies payments stuck > 10 minutes
- **Job timeout:** Handled gracefully, payment stays in processing until detected

### 7. Data Corruption Prevention
- **DB constraints:** NOT NULL, CHECK (amount > 0), UNIQUE (idempotency_key)
- **Model validations:** Amount, email format, currency whitelist
- **Transactions:** Atomic create + log operations

### 8. When NOT to Retry
- Validation errors (invalid card, insufficient funds)
- `NonRetryableError` — marked as permanently failed immediately
- Already in terminal status (completed, cancelled)

## Design Decisions

| Decision | Why |
|----------|-----|
| UUID primary keys | Prevents ID enumeration, safe for distributed systems |
| Idempotency via header | Industry standard (Stripe, Razorpay pattern) |
| `with_lock` (pessimistic) | Prevents race conditions on status transitions |
| `lock_version` (optimistic) | Detects concurrent updates without holding locks |
| Application-managed retries | More control than Sidekiq auto-retry (exponential backoff, retry limits) |
| Separate `payment_logs` table | Full audit trail without polluting the main table |
| Service objects | Separates business logic from controllers and jobs |
| Custom error classes | Clean distinction between retryable vs permanent failures |
| Simulated gateway | Demonstrates real-world failure handling without external dependencies |
| Status transition validation | Model-level guard prevents illegal state changes (e.g., completed → pending) |
| `perform_later` outside transaction | Prevents race condition where job runs before DB commit |

## Running Tests

```bash
bin/rails test                          # Run all tests
bin/rails test --verbose                # Verbose output
bin/rails test test/controllers/        # Only API tests
bin/rails test test/services/           # Only service tests
bin/rails test test/models/             # Only model tests
bin/rails test test/jobs/               # Only job tests
```

**Test coverage:** 73 tests, 149 assertions covering:
- Model validations, enums, scopes
- Idempotency checking
- Payment processing (success, retryable failure, non-retryable failure, exhausted retries)
- API endpoints (create, show, cancel)
- Edge cases (duplicates, cancellation conflicts, invalid params)
- Background job behavior

## Project Structure

```
app/
├── controllers/api/v1/payments_controller.rb   # REST API
├── models/
│   ├── payment_request.rb                      # Core model with status enum
│   └── payment_log.rb                          # Audit log model
├── services/
│   ├── payment_processor_service.rb            # Core processing logic
│   ├── idempotency_checker.rb                  # Duplicate detection
│   └── downstream_payment_gateway.rb           # Simulated external API
├── jobs/
│   └── payment_processor_job.rb                # Sidekiq background job
└── errors/
    ├── retryable_error.rb                      # Retryable failure class
    └── non_retryable_error.rb                  # Permanent failure class
```
