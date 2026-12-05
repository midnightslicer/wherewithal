require "test_helper"
require "turbo/broadcastable/test_helper"

# Plan changes reach everyone's open pages, wherever they're made from.
class RefreshesBudgetTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include Turbo::Broadcastable::TestHelper

  setup { @budget = budgets(:smiths) }

  test "adding, changing and removing a category refreshes the budget's pages" do
    category = nil
    assert_refreshes { category = @budget.categories.create!(name: "Pets", plan_type: "amount", amount_cents: 5_000) }
    assert_refreshes { category.update!(amount_cents: 6_000) }
    assert_refreshes { category.destroy! }
  end

  test "changing income refreshes the budget's pages" do
    source = income_sources(:paycheck)
    assert_refreshes { source.update!(name: "#{source.name} (new)") }
  end

  test "renaming the budget refreshes its pages" do
    assert_refreshes { @budget.update!(name: "The Smiths at home") }
  end

  test "another budget's change doesn't reach this one" do
    other = budgets(:joneses)
    perform_enqueued_jobs do
      assert_no_turbo_stream_broadcasts [ @budget, :members ] do
        other.update!(name: "#{other.name}!")
      end
    end
  end

  private

  def assert_refreshes(&)
    perform_enqueued_jobs do
      assert_turbo_stream_broadcasts([ @budget, :members ], &)
    end
  end
end
