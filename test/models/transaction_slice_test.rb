require "test_helper"

class TransactionSliceTest < ActiveSupport::TestCase
  setup do
    @budget = budgets(:smiths)
    @groceries = categories(:groceries)
    @household = @budget.categories.create!(name: "Household", amount: "100")
    @transaction = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
      mercury_id: "split-#{SecureRandom.hex(4)}", amount_cents: -14_219, status: "sent", counterparty_name: "Amazon",
      occurred_at: Time.current, occurred_on: Date.current)
  end

  def split(attributes)
    @transaction.split!(slices: attributes, by: users(:member))
  end

  test "a charge is split into signed slices that add up exactly" do
    split([ { category: @groceries, amount_cents: -6410 }, { category: @household, amount_cents: -3800 },
            { category: @household, amount_cents: -4009, note: "Books", items: [ { "name" => "Oat milk", "amount_cents" => 599 } ] } ])
    assert_equal [ -6410, -3800, -4009 ], @transaction.slices.map(&:amount_cents)
    assert_equal [ 0, 1, 2 ], @transaction.slices.map(&:position)
    assert @transaction.split?
    assert_equal "Split across 3 categories", @transaction.filing_label
    assert_equal 0, @transaction.slices_left_cents
    assert_equal "Oat milk", @transaction.slices.last.items.first["name"]
    assert @transaction.mixed_payee
  end

  test "a remainder never replaces the existing slices and says how much is left" do
    split([ { category: @groceries, amount_cents: -14_219 } ])
    error = assert_raises(ActiveRecord::RecordInvalid) do
      split([ { category: @groceries, amount_cents: -6410 }, { category: @household, amount_cents: -3800 } ])
    end
    assert_match "$40.09 left to place", error.message
    assert_equal [ -14_219 ], @transaction.reload.slices.map(&:amount_cents)
  end

  test "slices must be nonzero and have the parent's sign" do
    error = assert_raises(ActiveRecord::RecordInvalid) do
      split([ { category: @groceries, amount_cents: -12_000 }, { category: @household, amount_cents: 2219 } ])
    end
    assert_match "same sign", error.message
    assert_empty @transaction.reload.slices
    assert_raises(ActiveRecord::RecordInvalid) { split([ { category: @groceries, amount_cents: 0 } ]) }
  end

  test "a category on another budget and too many slices are refused" do
    assert_raises(ActiveRecord::RecordInvalid) do
      split([ { category: @groceries, amount_cents: -12_000 }, { category: categories(:joneses_payroll), amount_cents: -2219 } ])
    end
    assert_raises(ActiveRecord::RecordInvalid) do
      split(Array.new(31) { { category: @groceries, amount_cents: -1 } })
    end
  end

  test "notes and receipt items have plain limits" do
    assert_raises(ActiveRecord::RecordInvalid) do
      split([ { category: @groceries, amount_cents: -14_219, note: "x" * 501 } ])
    end
    assert_raises(ActiveRecord::RecordInvalid) do
      split([ { category: @groceries, amount_cents: -14_219, items: Array.new(101) { { "name" => "Thing" } } } ])
    end
  end

  test "one slice is an ordinary filing and income and transfer clear slices" do
    split([ { category: @groceries, amount_cents: -14_219 } ])
    assert_not @transaction.split?
    assert_equal @groceries, @transaction.single_category
    assert_equal "Groceries", @transaction.filing_label
    @transaction.file!(as: "income")
    assert_empty @transaction.reload.slices
    @transaction.split!(slices: [ { category: @household, amount_cents: -14_219 } ])
    @transaction.file!(as: "transfer")
    assert_empty @transaction.reload.slices
  end

  test "unfiling keeps slices as a draft and filing again collapses them" do
    split([ { category: @groceries, amount_cents: -6410 }, { category: @household, amount_cents: -7809 } ])
    @transaction.unfile!
    assert @transaction.reload.draft_slices?
    assert_equal 2, @transaction.slices.size
    assert_nil @transaction.filed_by
    @transaction.file!(as: "category", category: @groceries)
    assert_equal [ -14_219 ], @transaction.reload.slices.map(&:amount_cents)
  end

  test "cash keeps one slice and refuses the split editor" do
    cash = CashEntry.new(budget: @budget, payee: "Lunch", amount: "12", direction: "out", occurred_on: Date.current,
                         to: "category-#{@groceries.id}").tap { _1.save(by: users(:member)) }.transaction
    assert_equal [ @groceries ], cash.slices.map(&:category)
    assert_raises(ActiveRecord::RecordInvalid) do
      cash.split!(slices: [ { category: @groceries, amount_cents: -600 }, { category: @household, amount_cents: -600 } ])
    end
  end

  test "a refund is positive and links only to a charge on this budget" do
    charge = split([ { category: @groceries, amount_cents: -6410 }, { category: @household, amount_cents: -7809 } ])
    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
      mercury_id: "return-#{SecureRandom.hex(4)}", amount_cents: 2500, status: "sent", counterparty_name: "Amazon",
      occurred_at: Time.current, occurred_on: Date.current)
    refund.split!(slices: [ { category: @groceries, amount_cents: 1500 }, { category: @household, amount_cents: 1000 } ],
                  refund_of: charge, by: users(:member))
    assert_equal charge, refund.refund_of
    assert_equal [ 1500, 1000 ], refund.slices.map(&:amount_cents)
    assert_raises(ActiveRecord::RecordInvalid) do
      refund.split!(slices: [ { category: @groceries, amount_cents: 2500 } ], refund_of: bank_transactions(:joneses_secret))
    end
  end

  test "month and carried spending add each slice and refunds count against their category" do
    split([ { category: @groceries, amount_cents: -6410 }, { category: @household, amount_cents: -7809 } ])
    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
      mercury_id: "refund-#{SecureRandom.hex(4)}", amount_cents: 1000, status: "sent", counterparty_name: "Amazon",
      occurred_at: Time.current, occurred_on: Date.current)
    refund.split!(slices: [ { category: @groceries, amount_cents: 1000 } ])
    assert_equal 5410, @budget.plan.lines.find { _1.category == @groceries }.spent_cents
    assert_equal 7809, @budget.plan.lines.find { _1.category == @household }.spent_cents
    assert_equal [ @transaction.id ], @budget.bank_transactions.with_category(@household).pluck(:id)
    assert_equal [ refund.id ], @budget.bank_transactions.with_category(@groceries).where(id: refund.id).pluck(:id)
  end

  test "carried balances count each earlier slice and a refund against that category" do
    category = @budget.categories.create!(name: "Carry shop", amount: "100", carry_over: true,
                                         carries_from: Date.current.prev_month.beginning_of_month)
    day = Date.current.prev_month.beginning_of_month + 2
    charge = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
      mercury_id: "carry-#{SecureRandom.hex(4)}", amount_cents: -4000, status: "sent", counterparty_name: "Shop",
      occurred_at: day.to_time, occurred_on: day)
    charge.split!(slices: [ { category: category, amount_cents: -1000 }, { category: @groceries, amount_cents: -3000 } ])
    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
      mercury_id: "carry-refund-#{SecureRandom.hex(4)}", amount_cents: 500, status: "sent", counterparty_name: "Shop",
      occurred_at: day.to_time, occurred_on: day)
    refund.split!(slices: [ { category: category, amount_cents: 500 } ])
    assert_equal 9_500, @budget.plan(Date.current.next_month).lines.find { _1.category == category }.carried_cents
  end

  test "a category taken off keeps its slices, and the month still counts them" do
    category = @budget.categories.create!(name: "Old shop", amount: "20")
    split([ { category: category, amount_cents: -14_219 } ])
    category.take_off!
    plan = @budget.plan
    assert_equal [ [ category, 0, 14_219 ] ], plan.unplanned.map { [ _1.category, _1.planned_cents, _1.spent_cents ] }
    assert_equal 1, category.transaction_slices.count
  end

  test "splitting a refund again keeps its link unless told otherwise" do
    charge = split([ { category: @groceries, amount_cents: -14_219 } ])
    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
      mercury_id: "return-#{SecureRandom.hex(4)}", amount_cents: 2500, status: "sent", counterparty_name: "Amazon",
      occurred_at: Time.current, occurred_on: Date.current)
    refund.split!(slices: [ { category: @groceries, amount_cents: 2500 } ], refund_of: charge)
    refund.split!(slices: [ { category: @household, amount_cents: 2500 } ])
    assert_equal charge, refund.reload.refund_of
    refund.split!(slices: [ { category: @household, amount_cents: 2500 } ], refund_of: nil)
    assert_nil refund.reload.refund_of
  end

  test "a $0 transaction files under one category and can't be split" do
    @transaction.update!(amount_cents: 0)
    @transaction.file!(as: "category", category: @groceries)
    assert_equal [ 0 ], @transaction.reload.slices.map(&:amount_cents)
    assert_raises(ActiveRecord::RecordInvalid) do
      split([ { category: @groceries, amount_cents: 0 }, { category: @household, amount_cents: 0 } ])
    end
    assert_raises(ActiveRecord::RecordInvalid) do
      split([ { category: @groceries, amount_cents: -5 }, { category: @household, amount_cents: 5 } ])
    end
  end

  test "unfiling a one-category filing leaves nothing behind" do
    @transaction.file!(as: "category", category: @groceries)
    @transaction.unfile!
    assert_empty @transaction.reload.slices
    assert_not @transaction.draft_slices?
  end
end

class MixedPayeeTest < ActiveSupport::TestCase
  test "marking a shop deletes its rule, learning refuses, and forgetting lets rules return" do
    budget = budgets(:smiths)
    transaction = bank_transactions(:kroger)
    transaction.file!(as: "category", category: categories(:groceries))
    rule = budget.filing_rules.create!(match: transaction.match_key, filed_as: "category", category: categories(:groceries))
    MixedPayee.mark!(transaction, by: users(:member))
    assert_not FilingRule.exists?(rule.id)
    assert transaction.mixed_payee
    assert_nil FilingRule.learn(transaction, by: users(:member))
    marker = budget.mixed_payees.find_by!(match: transaction.match_key)
    marker.forget!
    assert_not transaction.reload.mixed_payee
    assert FilingRule.learn(transaction, by: users(:member))
  end

  test "a payee that's only numbers is matched whole; others still lose theirs" do
    assert_equal [ "1099", "#4471", "kroger" ], [ "1099", "#4471", "Kroger #512" ].map { BankTransaction.match_key(_1) }
  end

  test "filing one that someone else filed since it was loaded never counts it twice" do
    groceries, savings = categories(:groceries), categories(:savings)
    stale = ->(&change) do
      transaction = BankTransaction.includes(:slices).find(bank_transactions(:kroger).id)
      transaction.unfile!
      transaction = BankTransaction.includes(:slices).find(transaction.id)
      BankTransaction.find(transaction.id).file!(as: "category", category: groceries)
      change.call(transaction)
      transaction.class.find(transaction.id).slices.pluck(:category_id, :amount_cents)
    end

    assert_equal [ [ savings.id, -12_345 ] ], stale.call { _1.file!(as: "category", category: savings) }
    assert_equal [ [ savings.id, -12_345 ] ], stale.call { _1.split!(slices: [ { category: savings, amount_cents: -12_345 } ]) }
    assert_empty stale.call { _1.file!(as: "transfer") }
    assert_empty stale.call { _1.unfile! }
  end

  test "a rule leaves alone what someone filed while it was looking" do
    transaction = BankTransaction.includes(:slices).find(bank_transactions(:kroger).id)
    budgets(:smiths).filing_rules.create!(match: transaction.match_key, filed_as: "category", category: categories(:savings))
    BankTransaction.find(transaction.id).file!(as: "category", category: categories(:groceries), by: users(:admin))
    assert_equal 0, FilingRule.apply(budgets(:smiths), [ transaction ])
    assert_equal [ categories(:groceries).id ], TransactionSlice.where(bank_transaction_id: transaction.id).pluck(:category_id)
  end
end
