# Cash: an account of the budget's own, not from Mercury, whose
# transactions people type in (CashEntry).
class AddCash < ActiveRecord::Migration[8.1]
  def change
    change_column_null :bank_accounts, :mercury_connection_id, true
    add_reference :bank_transactions, :entered_by, foreign_key: { to_table: :users, on_delete: :nullify }
  end
end
