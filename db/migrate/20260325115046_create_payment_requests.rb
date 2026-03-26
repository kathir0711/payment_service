class CreatePaymentRequests < ActiveRecord::Migration[7.2]
  def change
    create_table :payment_requests, id: :uuid do |t|
      t.string :idempotency_key, null: false
      t.decimal :amount, precision: 12, scale: 2, null: false
      t.string :currency, null: false, default: "INR"
      t.string :customer_email, null: false
      t.string :description
      t.integer :status, null: false, default: 0
      t.integer :retry_count, null: false, default: 0
      t.integer :max_retries, null: false, default: 3
      t.text :error_message
      t.datetime :processed_at
      t.integer :lock_version, null: false, default: 0

      t.timestamps
    end

    add_index :payment_requests, :idempotency_key, unique: true
    add_index :payment_requests, :status
    add_index :payment_requests, :customer_email
    add_index :payment_requests, :created_at

    reversible do |dir|
      dir.up do
        execute <<-SQL
          ALTER TABLE payment_requests
          ADD CONSTRAINT check_positive_amount
          CHECK (amount > 0);
        SQL
      end
    end
  end
end
