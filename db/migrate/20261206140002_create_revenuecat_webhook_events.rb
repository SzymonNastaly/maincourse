class CreateRevenuecatWebhookEvents < ActiveRecord::Migration[8.1]
  def up
    create_table :revenuecat_webhook_events do |t|
      t.string :event_id, null: false
      t.string :event_type, null: false
      t.bigint :event_timestamp_ms
      t.datetime :created_at, null: false
    end

    add_index :revenuecat_webhook_events, :event_id, unique: true
    add_index :revenuecat_webhook_events, :created_at

    add_column :users, :revenuecat_last_event_at_ms, :bigint
  end

  def down
    # Use SQLite's native DROP COLUMN to avoid Rails rebuilding `users` and firing
    # ON DELETE CASCADE / SET NULL foreign-key actions on child tables.
    execute "ALTER TABLE users DROP COLUMN revenuecat_last_event_at_ms"
    drop_table :revenuecat_webhook_events
  end
end
