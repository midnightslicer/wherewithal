# Who started each budget, and how many someone may start: an admin's
# invitees get User::BUDGET_ALLOWANCE; the people they invite get none.
class AddBudgetAllowance < ActiveRecord::Migration[8.1]
  def up
    add_column :users, :budget_allowance, :integer, null: false, default: 0
    add_reference :budgets, :started_by, foreign_key: { to_table: :users, on_delete: :nullify }

    # People an admin already invited (matched by the invitation's email).
    execute <<~SQL
      UPDATE users SET budget_allowance = 5
      WHERE admin = 0 AND email IN (
        SELECT invitations.email FROM invitations
        JOIN users inviters ON inviters.id = invitations.invited_by_id
        WHERE inviters.admin = 1 AND invitations.accepted_at IS NOT NULL AND invitations.email IS NOT NULL)
    SQL
  end

  def down
    remove_reference :budgets, :started_by
    remove_column :users, :budget_allowance
  end
end
