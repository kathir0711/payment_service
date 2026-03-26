class CreatePaymentLogs < ActiveRecord::Migration[7.2]
  def change
    create_table :payment_logs, id: :uuid do |t|
      t.references :payment_request, null: false, foreign_key: true, type: :uuid
      t.string :event, null: false
      t.text :message
      t.jsonb :metadata, default: {}

      t.datetime :created_at, null: false
    end

    add_index :payment_logs, :event
    add_index :payment_logs, :created_at
  end
end
