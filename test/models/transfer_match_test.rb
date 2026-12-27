require "test_helper"

# Money moved between two banks must not count as spending and as income.
class TransferMatchTest < ActiveSupport::TestCase
  CARD_PAYMENT = TransferMatch::CARD_PAYMENT

  setup do
    @budget = budgets(:smiths)
    chase = @budget.plaid_connections.create!(name: "Ours", institution_name: "Chase", item_id: "i-1", access_token: "a-1")
    ally = @budget.plaid_connections.create!(name: "Ally", institution_name: "Ally Bank", item_id: "i-2", access_token: "a-2")
    @mercury = bank_accounts(:smiths_checking)
    @chase = @budget.bank_accounts.create!(plaid_connection: chase, mercury_id: "chase", name: "TOTAL CHECKING", last_four: "1111")
    @card = @budget.bank_accounts.create!(plaid_connection: chase, mercury_id: "card", name: "SAPPHIRE", last_four: "2222", account_type: "credit")
    @ally = @budget.bank_accounts.create!(plaid_connection: ally, mercury_id: "ally", name: "Online Savings", last_four: "33")
  end

  test "Mercury to another bank, named at either end" do
    assert_transfer add(@mercury, -500, "Dana Smith", kind: "externalTransfer"), add(@chase, 500, "MERCURY ACH TRANSFER", "TRANSFER_IN_ACCOUNT_TRANSFER", days: 4)
    assert_transfer add(@chase, -70, "Online transfer", "TRANSFER_OUT_ACCOUNT_TRANSFER"), add(@mercury, 70, "Chase", kind: "externalTransfer")
  end

  test "a card paid from Mercury, from the same bank, or from a third" do
    assert_transfer add(@mercury, -210, "Card Services", kind: "externalTransfer"), add(@card, 210, "Payment Thank You", CARD_PAYMENT)
    assert_transfer add(@chase, -211, "Payment to card", CARD_PAYMENT), add(@card, 211, "Payment Thank You", CARD_PAYMENT)
    assert_transfer add(@ally, -212, "Card autopay", CARD_PAYMENT), add(@card, 212, "Payment Thank You", CARD_PAYMENT)
  end

  test "both sides called a transfer" do
    assert_transfer add(@chase, -90, "Online transfer", "TRANSFER_OUT_SAVINGS"), add(@ally, 90, "Deposit", "TRANSFER_IN_ACCOUNT_TRANSFER")
  end

  test "money that only happens to match waits in the tray" do
    assert_waiting add(@chase, 50, "Zelle from Sam", "TRANSFER_IN_ACCOUNT_TRANSFER"), add(@mercury, -50, "Diner", kind: "debitCardTransaction")
    assert_waiting add(@chase, 60, "Zelle from Sam", "TRANSFER_IN_ACCOUNT_TRANSFER"), add(@mercury, -60, "Landlord", kind: "externalTransfer")
    assert_waiting add(@card, 40, "Target", "GENERAL_MERCHANDISE_SUPERSTORES"), add(@mercury, -40, "Other card", kind: "externalTransfer")
    # A card payment is no pair for a refund on another card.
    assert_waiting add(@chase, -45, "Payment to card", CARD_PAYMENT), add(@card, 45, "Target", "GENERAL_MERCHANDISE_SUPERSTORES")
    # Two digits at the end of a shop's name aren't an account.
    assert_waiting add(@chase, -33, "Shop 33", "GENERAL_MERCHANDISE_OTHER"), add(@mercury, 33, "Shop", kind: "other")
    assert_waiting add(@chase, -80, "Online transfer", "TRANSFER_OUT_SAVINGS"), add(@ally, 80, "Deposit", "TRANSFER_IN_SAVINGS", days: 6)
  end

  test "Mercury's own pairs still have three days" do
    credit = @budget.bank_accounts.create!(mercury_connection: @mercury.mercury_connection, mercury_id: "io", name: "Mercury credit", account_type: "credit")
    assert_transfer add(@mercury, -21, "Mercury Credit"), add(credit, 21, "Mercury Checking ••4821", days: 3)
    assert_waiting add(@mercury, -22, "Mercury Credit"), add(credit, 22, "Mercury Checking ••4821", days: 4)
  end

  private

  def add(account, dollars, payee, category = nil, kind: nil, days: 0)
    @budget.bank_transactions.create!(bank_account: account, mercury_id: SecureRandom.uuid, amount_cents: dollars * 100, status: "sent", kind: kind,
                                      counterparty_name: payee, mercury_category: category, occurred_on: Date.current + days, occurred_at: Time.current)
  end

  def assert_transfer(*pair)
    TransferMatch.apply(@budget, [ pair.last ])
    assert_equal [ [ "transfer", "rule" ] ] * 2, pair.map { [ _1.reload.filed_as, _1.filed_via ] }
  end

  def assert_waiting(*pair)
    TransferMatch.apply(@budget, pair)
    assert_equal [ nil, nil ], pair.map { _1.reload.filed_as }, pair.map(&:payee).to_sentence
  end
end
