class CreatePendingAppleRevocations < ActiveRecord::Migration[8.1]
  def change
    create_table :pending_apple_revocations do |t|
      t.text :refresh_token, null: false
      t.string :client_id, null: false
      t.integer :attempts, default: 0, null: false
      t.text :last_error

      t.timestamps
    end
  end
end
