# One name box becomes two: a first name (shown almost everywhere) and an
# optional last name (shown where people need telling apart). Names already
# typed as "First Last" are split at the first space.
class SplitUserNames < ActiveRecord::Migration[8.1]
  def up
    rename_column :users, :display_name, :first_name
    add_column :users, :last_name, :string
    execute <<~SQL
      UPDATE users
      SET last_name = NULLIF(TRIM(SUBSTR(TRIM(first_name), INSTR(TRIM(first_name), ' ') + 1)), ''),
          first_name = TRIM(SUBSTR(TRIM(first_name), 1, INSTR(TRIM(first_name), ' ') - 1))
      WHERE INSTR(TRIM(first_name), ' ') > 0
    SQL
  end

  def down
    execute "UPDATE users SET first_name = first_name || ' ' || last_name WHERE last_name IS NOT NULL AND last_name <> ''"
    remove_column :users, :last_name
    rename_column :users, :first_name, :display_name
  end
end
