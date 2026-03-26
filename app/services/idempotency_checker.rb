class IdempotencyChecker
  Result = Struct.new(:duplicate?, :existing_record, keyword_init: true)

  def self.call(idempotency_key)
    existing = PaymentRequest.find_by(idempotency_key: idempotency_key)

    if existing
      existing.log_event!("duplicate_rejected",
                          message:  "Duplicate request rejected",
                          metadata: { original_status: existing.status }
      )

      Result.new(duplicate?: true, existing_record: existing)
    else
      Result.new(duplicate?: false, existing_record: nil)
    end
  end
end
