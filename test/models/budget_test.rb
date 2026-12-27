require "test_helper"

class BudgetTest < ActiveSupport::TestCase
  setup { @smiths = budgets(:smiths) }

  test "the month plan: income first, then must-pays, then percentages and the rest" do
    plan = @smiths.plan(Date.current)
    assert_equal 300_000, plan.income_planned_cents
    assert_equal [ "Rent" ], plan.must_pay.map { _1.category.name }
    assert_equal [ "Savings" ], plan.percentages.map { _1.category.name }
    assert_equal [ "Groceries" ], plan.everything_else.map { _1.category.name }
    assert_equal 30_000, plan.percentages.first.planned_cents # 10% of $3,000
    assert_equal 300_000 - 165_000, plan.after_must_pay_cents
    assert_equal 300_000 - 165_000 - 80_000 - 30_000, plan.left_to_plan_cents
    rent = plan.must_pay.first
    assert_equal [ 165_000, 0, 100 ], [ rent.spent_cents, rent.left_cents, rent.progress ]
    assert_equal 1, plan.unsorted_count
  end

  test "transactions on an account that doesn't count, and failed ones, are left out" do
    bank_transactions(:kroger).file!(as: "category", category: categories(:groceries))
    assert_equal 12_345, @smiths.plan(Date.current).lines.find { _1.category.name == "Groceries" }.spent_cents

    bank_transactions(:kroger).update!(status: "failed")
    assert_equal 0, @smiths.plan(Date.current).lines.find { _1.category.name == "Groceries" }.spent_cents

    bank_transactions(:kroger).update!(status: "sent")
    bank_accounts(:smiths_checking).update!(included: false)
    assert_equal 0, @smiths.plan(Date.current).spent_cents
  end

  test "income sources become a monthly figure" do
    source = @smiths.income_sources.new(name: "Check", amount: "$1,000", frequency: "biweekly")
    assert_equal 216_667, source.monthly_cents # 26 checks a year
  end

  test "money that can't be read is an error, never $0" do
    category = @smiths.categories.new(name: "Kids", plan_type: "amount", amount: "lots")
    assert_not category.valid?
    assert category.errors.include?(:amount)
    assert_equal 124_950, Money.parse("$1,249.50")
    assert_nil Money.parse("twelve")
  end

  test "a percent category ignores the amount field and the other way round" do
    category = @smiths.categories.new(name: "Giving", plan_type: "percent", percent: "12.5", amount: "")
    assert category.valid?, category.errors.full_messages.to_sentence
    assert_equal 1250, category.percent_bps
  end

  test "a category taken off the plan stays in earlier months" do
    categories(:rent).take_off!
    assert_not_includes @smiths.categories_in, categories(:rent)
    assert_includes @smiths.categories_in(Date.current.prev_month), categories(:rent)
    brand_new = @smiths.categories.create!(name: "Typo", amount: "5")
    brand_new.take_off!
    assert_not Category.exists?(brand_new.id)
  end

  test "match keys ignore store numbers and case" do
    assert_equal BankTransaction.match_key("KROGER #977"), BankTransaction.match_key("Kroger #512")
    assert_equal "shell", BankTransaction.match_key("Shell ••4471")
  end
end
