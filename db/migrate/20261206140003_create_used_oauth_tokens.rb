class CreateUsedOauthTokens < ActiveRecord::Migration[8.1]
  def change
    create_table :used_oauth_tokens do |t|
      t.string :token_digest, null: false
      t.datetime :expires_at, null: false
      t.datetime :created_at, null: false
    end

    add_index :used_oauth_tokens, :token_digest, unique: true
    add_index :used_oauth_tokens, :expires_at
  end
end
