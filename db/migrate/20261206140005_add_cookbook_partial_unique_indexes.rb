class AddCookbookPartialUniqueIndexes < ActiveRecord::Migration[8.1]
  def change
    reversible do |dir|
      dir.up do
        demote_duplicate_cookbook_owners
        expire_duplicate_pending_invitations
      end
    end

    add_index :cookbook_memberships, :cookbook_id,
      unique: true,
      where: "role = 0",
      name: "index_cookbook_memberships_one_owner_per_cookbook"

    add_index :cookbook_invitations, :cookbook_id,
      unique: true,
      where: "status = 0",
      name: "index_cookbook_invitations_one_pending_per_cookbook"
  end

  private

  def demote_duplicate_cookbook_owners
    execute(<<~SQL)
      UPDATE cookbook_memberships
      SET role = 1
      WHERE role = 0
        AND id NOT IN (
          SELECT MIN(id)
          FROM cookbook_memberships
          WHERE role = 0
          GROUP BY cookbook_id
        )
    SQL
  end

  def expire_duplicate_pending_invitations
    execute(<<~SQL)
      UPDATE cookbook_invitations
      SET status = 3
      WHERE status = 0
        AND id NOT IN (
          SELECT MAX(id)
          FROM cookbook_invitations
          WHERE status = 0
          GROUP BY cookbook_id
        )
    SQL
  end
end
