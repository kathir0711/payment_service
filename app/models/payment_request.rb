class PaymentRequest < ApplicationRecord
  has_many :payment_logs, dependent: :destroy

  enum :status, { pending: 0, processing: 1, completed: 2, failed: 3, cancelled: 4 }

  # Valid status transitions — prevents illegal state changes
  VALID_TRANSITIONS = {
    "pending"    => %w[processing failed cancelled],
    "processing" => %w[completed failed cancelled],
    "failed"     => %w[processing failed],  # retry goes back to processing
    "completed"  => [],                      # terminal — no transitions allowed
    "cancelled"  => []                       # terminal — no transitions allowed
  }.freeze

  validates :idempotency_key, presence: true, uniqueness: true
  validates :amount, presence: true, numericality: { greater_than: 0 }
  validates :currency, presence: true, inclusion: { in: %w[INR USD EUR GBP] }
  validates :customer_email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validate :validate_status_transition, if: :status_changed?

  scope :stuck_processing, -> { processing.where("updated_at < ?", 10.minutes.ago) }
  scope :retryable, -> { failed.where("retry_count < max_retries") }

  def can_cancel?
    pending? || processing?
  end

  def terminal_status?
    completed? || cancelled?
  end

  def retryable?
    failed? && retry_count < max_retries
  end

  def log_event!(event, message: nil, metadata: {})
    payment_logs.create!(
      event:    event,
      message:  message,
      metadata: metadata
    )
  end

  private

  def validate_status_transition
    return unless status_was # skip on create

    allowed = VALID_TRANSITIONS.fetch(status_was, [])
    return if allowed.include?(status)

    errors.add(:status, "cannot transition from #{status_was} to #{status}")
  end
end
