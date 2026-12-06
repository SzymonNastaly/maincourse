class CreateRecipeImportEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :recipe_import_events do |t|
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.references :recipe, foreign_key: { on_delete: :nullify }
      t.string :source_type, null: false
      t.datetime :created_at, null: false
    end

    add_index :recipe_import_events, [ :user_id, :created_at ]

    reversible do |dir|
      dir.up { backfill_current_month_imports }
    end
  end

  private

  def backfill_current_month_imports
    month_start = Time.current.beginning_of_month.utc
    sql = ActiveRecord::Base.sanitize_sql_array([ <<~SQL, month_start ])
      INSERT INTO recipe_import_events (user_id, recipe_id, source_type, created_at)
      SELECT
        user_id,
        id,
        CASE WHEN source_url IS NOT NULL AND source_url != '' THEN 'url' ELSE 'legacy' END,
        created_at
      FROM recipes
      WHERE created_at >= ?
        AND import_status != 2
        AND starter_recipe_key IS NULL
        AND user_id IS NOT NULL
    SQL
    execute(sql)
  end
end
