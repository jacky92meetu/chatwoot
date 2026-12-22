# Baseline migration.
#
# The complete schema is defined in db/schema.rb (version 20261231001500) and is
# loaded with `rails db:schema:load` or `rails db:prepare` on a new database.
# Add future schema migrations with timestamps newer than this baseline.
class InitSchema < ActiveRecord::Migration[7.2]
  def up
    # No-op: the baseline schema is loaded from db/schema.rb.
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'The baseline schema cannot be rolled back'
  end
end
