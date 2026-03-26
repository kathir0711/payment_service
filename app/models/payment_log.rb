class PaymentLog < ApplicationRecord
  belongs_to :payment_request

  validates :event, presence: true

  EVENTS = %w[
    created
    processing
    completed
    failed
    cancelled
    retried
    duplicate_rejected
    cancellation_rejected
  ].freeze

  validates :event, inclusion: { in: EVENTS }
end
