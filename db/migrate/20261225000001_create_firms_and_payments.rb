class CreateFirmsAndPayments < ActiveRecord::Migration[8.1]
  # Columns and types are fixed by the brief, hence integer ids and no timestamps.
  # The constraints are ours: they guard writes that bypass the service.
  def change
    create_table :firms, id: :integer do |t|
      t.text :name, null: false
      t.integer :balance_cents, null: false
      t.text :uuid, null: false

      t.index :uuid, unique: true
      t.check_constraint "balance_cents >= 0", name: "firms_balance_cents_non_negative"
    end

    create_table :payments, id: :integer do |t|
      t.integer :payer_firm_id, null: false
      t.integer :payee_firm_id, null: false
      t.integer :amount_cents, null: false
      t.text :description, null: false

      t.foreign_key :firms, column: :payer_firm_id
      t.foreign_key :firms, column: :payee_firm_id
      t.check_constraint "amount_cents > 0", name: "payments_amount_cents_positive"
    end
  end
end
