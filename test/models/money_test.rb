require "test_helper"

class MoneyTest < ActiveSupport::TestCase
  test "format reads like number_to_currency: cents only when there are some" do
    { 0 => "$0", 5 => "$0.05", 100 => "$1", 12_345 => "$123.45", 100_000 => "$1,000", -1 => "-$0.01",
      -123_456_789 => "-$1,234,567.89", 99_999_900 => "$999,999" }.each do |cents, text|
      assert_equal text, Money.format(cents)
    end
  end

  test "format agrees with number_to_currency everywhere" do
    helper = ActionController::Base.helpers
    [ 7, 99, 101, 1_000_00, 1_000_01, -50_000, 12_345_678_901 ].each do |cents|
      expected = helper.number_to_currency(cents / 100.0, precision: (cents % 100).zero? ? 0 : 2, negative_format: "-%u%n")
      assert_equal expected, Money.format(cents)
    end
  end
end
