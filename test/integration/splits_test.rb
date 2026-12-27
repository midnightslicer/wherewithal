require "test_helper"

class SplitsTest < ActionDispatch::IntegrationTest
  setup { sign_in users(:member) }

  def split_params(total = -12_345)
    [
      { category_id: categories(:groceries).id, amount_cents: total / 2, note: "Food", items: [ { name: "Milk", amount_cents: -300 } ] },
      { category_id: categories(:savings).id, amount_cents: total - total / 2 }
    ]
  end

  # As the editor posts them: parts in dollars, receipt items in the cents
  # their hidden fields hold.
  def web_slices(parts = split_params)
    parts.map { |part| part.merge(amount_cents: Money.format_plain(part[:amount_cents])) }
  end

  # What a browser would send from the editor on the page.
  def editor_fields
    css_select("form.split-editor").first.css("input[name], select[name]").reject { |field| field.ancestors("template").any? }.to_h do |field|
      value = field.name == "select" ? (field.at_css("option[selected]") || field.at_css("option"))["value"] : field["value"]
      [ field["name"], value.to_s ]
    end.except("commit")
  end

  def refund_of(charge, amount_cents: 2500)
    budgets(:smiths).bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-refund-#{SecureRandom.hex(4)}",
      amount_cents: amount_cents, status: "sent", counterparty_name: charge.payee, occurred_at: Time.current, occurred_on: Date.current)
  end

  test "the tray has no editor until its lazy frame is asked for one" do
    get root_path
    assert_select ".tray-item[data-split-url=?]", new_transaction_split_path(bank_transactions(:kroger))
    assert_select "turbo-frame#split_editor:not([src]) form", 0
    assert_select "button.tray-split", text: /Split across categories/
  end

  test "the editor opens in the tray frame and on a transaction page without JavaScript" do
    get new_transaction_split_path(bank_transactions(:kroger)), headers: { "Turbo-Frame" => "split_editor" }
    assert_response :success
    assert_select "turbo-frame#split_editor form[action=?]", transaction_splits_path(bank_transactions(:kroger))
    assert_select "input[name='slices[0][amount_cents]']"
    assert_select "template input[name='slices[INDEX][amount_cents]'][type='text']"
    assert_select "template input[name='slices[INDEX][note]'][type='text']"
    assert_select "input[type=submit][value='File it']"

    get new_transaction_split_path(bank_transactions(:kroger))
    assert_response :success
    assert_select ".transaction-detail .page-header h1", /Split Kroger/
    assert_select ".transaction-detail .form-card turbo-frame#split_editor form.split-editor[data-controller='splits keep-draft'][action=?]", transaction_splits_path(bank_transactions(:kroger))
    assert_select ".page-header a[href=?]", bank_transactions_path(month: Date.current.strftime("%Y-%m")), text: "Back to Activity"
  end

  test "a split saves its parts, receipt items and mixed-payee marker" do
    transaction = bank_transactions(:kroger)
    post transaction_splits_path(transaction), params: { slices: web_slices }
    assert_redirected_to root_path
    transaction.reload
    assert transaction.split?
    assert_equal "Split across 2 categories", transaction.filing_label
    assert_equal [ categories(:groceries), categories(:savings) ], transaction.slices.map(&:category)
    assert_equal [ -6_173, -6_172 ], transaction.slices.map(&:amount_cents)
    assert_equal [ { "name" => "Milk", "amount_cents" => -300 } ], transaction.slices.first.items
    assert transaction.mixed_payee
    assert budgets(:smiths).mixed_payees.exists?(match: transaction.match_key)
  end

  test "real form-encoded indexed slice and item fields save like browser submissions" do
    transaction = bank_transactions(:kroger)
    post transaction_splits_path(transaction), params: { slices: {
      "0" => { category_id: categories(:groceries).id, amount_cents: "61.73", note: "Food",
               items: { "0" => { name: "Milk", amount_cents: "300" } } },
      "1" => { category_id: categories(:savings).id, amount_cents: "61.72" }
    } }

    assert_redirected_to root_path
    assert_equal [ -6173, -6172 ], transaction.reload.slices.map(&:amount_cents)
    assert_equal [ { "name" => "Milk", "amount_cents" => 300 } ], transaction.slices.first.items
  end

  test "a refund follows its positive direction even when minus signs are typed" do
    refund = budgets(:smiths).bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
      mercury_id: "txn-refund-magnitudes", amount_cents: 2500, status: "sent", counterparty_name: "Shop",
      occurred_at: Time.current, occurred_on: Date.current)
    post transaction_splits_path(refund), params: { slices: web_slices([
      { category_id: categories(:groceries).id, amount_cents: -1500 },
      { category_id: categories(:savings).id, amount_cents: -1000 }
    ]) }

    assert_redirected_to root_path
    assert_equal [ 1500, 1000 ], refund.reload.slices.map(&:amount_cents)
  end

  test "one part saves as an ordinary filing, without marking a mixed payee" do
    transaction = bank_transactions(:kroger)
    post transaction_splits_path(transaction), params: { slices: web_slices([ { category_id: categories(:groceries).id, amount_cents: transaction.amount_cents } ]) }
    assert_redirected_to root_path
    assert_equal categories(:groceries), transaction.reload.single_category
    assert_not transaction.split?
    assert_not transaction.mixed_payee
    assert_empty budgets(:smiths).mixed_payees
  end

  test "a remainder error changes nothing and keeps what was typed" do
    transaction = bank_transactions(:kroger)
    post transaction_splits_path(transaction), params: { slices: web_slices([ split_params.first, split_params.second.merge(amount_cents: -6000) ]) }
    assert_response :unprocessable_content
    assert_nil transaction.reload.filed_as
    assert_empty transaction.slices
    assert_select ".flash-alert", /left to place/
    assert_select "input[name='slices[0][note]'][value='Food']"
  end

  test "without JavaScript a part can be added and removed before filing" do
    transaction = bank_transactions(:kroger)
    post transaction_splits_path(transaction), params: { slices: web_slices([ split_params.first ]), add_slice: "1" }
    assert_response :unprocessable_content
    assert_select ".split-rows > .split-row", 2

    post transaction_splits_path(transaction), params: { slices: web_slices, remove_slice: "1" }
    assert_response :unprocessable_content
    assert_select ".split-rows > .split-row", 1
    assert_nil transaction.reload.filed_as
  end

  test "existing receipt items are read-only chips and survive a save unchanged" do
    transaction = bank_transactions(:kroger)
    original = transaction.split!(slices: split_params, by: users(:member))
    original_items = original.slices.first.items
    get edit_transaction_split_path(transaction)
    assert_select ".split-items-readonly .status-chip", text: /Milk/
    assert_select ".split-items-readonly input[type=hidden][name='slices[0][items][0][name]'][value='Milk']"
    assert_select ".split-items-readonly input[type=hidden][name='slices[0][items][0][amount_cents]'][value='-300']"
    assert_select ".split-items-readonly input:not([type=hidden])", 0
    assert_select "button[name=add_item], button[name=remove_item]", 0
    assert_select "input[name='slices[0][note]']"
    post transaction_splits_path(transaction), params: { slices: web_slices }, headers: { "Turbo-Frame" => "split_editor" }
    assert_redirected_to root_path
    assert_equal original_items, transaction.reload.slices.first.items
  end

  test "validation keeps the full page for no-JavaScript and returns only the editor to its frame" do
    transaction = bank_transactions(:kroger)
    params = { slices: web_slices([ split_params.first, split_params.second.merge(amount_cents: -6000) ]) }
    post transaction_splits_path(transaction), params: params
    assert_response :unprocessable_content
    assert_select ".transaction-detail .page-header h1", /Split Kroger/
    assert_select ".transaction-detail form.split-editor"
    assert_select ".flash-alert", /left to place/

    post transaction_splits_path(transaction), params: params, headers: { "Turbo-Frame" => "split_editor" }
    assert_response :unprocessable_content
    assert_select ".transaction-detail", 0
    assert_select "turbo-frame#split_editor form.split-editor"
    assert_nil transaction.reload.filed_as
  end

  test "malformed add and remove indexes leave the editor intact with an error" do
    transaction = bank_transactions(:kroger)
    cases = [
      { remove_slice: "99" }, { remove_slice: "-1" }, { remove_slice: "nonsense" }
    ]
    cases.each do |adjustment|
      post transaction_splits_path(transaction), params: { slices: web_slices }.merge(adjustment)
      assert_response :unprocessable_content
      assert_select ".transaction-detail form.split-editor"
      assert_select ".split-rows > .split-row", 2
      assert_select ".flash-alert", /Nothing was changed/
    end
    assert_nil transaction.reload.filed_as
  end

  test "cash transactions are redirected away from the split editor" do
    entry = CashEntry.new(budget: budgets(:smiths), payee: "Cash groceries", amount: "20", to: "category-#{categories(:groceries).id}")
    assert entry.save(by: users(:member))
    transaction = entry.transaction
    assert transaction.cash?
    get new_transaction_split_path(transaction)
    assert_redirected_to bank_transaction_path(transaction)
    get edit_transaction_split_path(transaction)
    assert_redirected_to bank_transaction_path(transaction)
    post transaction_splits_path(transaction), params: { slices: web_slices }
    assert_redirected_to bank_transaction_path(transaction)
    assert_equal 1, transaction.reload.slices.size
  end

  test "unfiling keeps a split as a draft and the editor opens it prefilled" do
    transaction = bank_transactions(:kroger)
    transaction.split!(slices: split_params, by: users(:member))
    delete transaction_filing_path(transaction)
    assert transaction.reload.draft_slices?
    assert_equal 2, transaction.slices.size
    assert_nil transaction.refund_of_id
    get root_path
    assert_select "##{dom_id(transaction)}", /Split draft/
    get new_transaction_split_path(transaction)
    assert_select "input[name='slices[0][amount_cents]'][value='61.73']"
    assert_select "input[name='slices[0][note]'][value='Food']"
    assert_select "input[name='slices[0][items][0][name]'][value='Milk']"
  end

  test "a changed charge keeps its split as a draft and says it needs review" do
    transaction = bank_transactions(:kroger)
    transaction.split!(slices: split_params, by: users(:member))
    transaction.update_columns(amount_cents: -13_000)
    transaction.unfile!
    assert transaction.reload.draft_slices?
    assert transaction.split_changed?
    get root_path
    assert_select "##{dom_id(transaction)}", /Amount changed: review the split/
  end

  test "a split has a revise link and its parts on the transaction page" do
    transaction = bank_transactions(:kroger)
    transaction.split!(slices: split_params, by: users(:member))
    get bank_transaction_path(transaction)
    assert_select ".split-display .item-card", 2
    assert_select ".split-display", /Food/
    assert_select ".split-receipt", /Milk/
    assert_select "a[href=?]", edit_transaction_split_path(transaction, return_to: "transaction"), text: /Change the split/
    assert_select "input[name=remember][disabled]"
  end

  test "Activity finds a split through either category and shows that category's part" do
    transaction = bank_transactions(:kroger)
    transaction.split!(slices: split_params, by: users(:member))
    get bank_transactions_path(category: categories(:groceries).id, month: Date.current.strftime("%Y-%m"))
    assert_response :success
    assert_select "##{dom_id(transaction)} .split-chip", /Split across 2 categories/
    assert_select "##{dom_id(transaction)} .split-category-amount", "$61.73"
    assert_select "##{dom_id(transaction)} .split-parts", /Groceries: \$61.73 · Savings: \$61.72/
    get bank_transactions_path(category: categories(:savings).id)
    assert_select "##{dom_id(transaction)} .split-category-amount", "$61.72"
  end

  test "Activity searches payees and receipt notes" do
    transaction = bank_transactions(:kroger)
    transaction.split!(slices: split_params.tap { _1.first[:note] = "Weekly shop" }, by: users(:member))
    get bank_transactions_path(q: "Kroger")
    assert_select "##{dom_id(transaction)}"
    get bank_transactions_path(q: "Weekly shop")
    assert_select "##{dom_id(transaction)}"
    get bank_transactions_path(q: "No such payee")
    assert_select ".empty-state", /Nothing matches that search/
    # Receipt items match on their names, not on the JSON around them.
    get bank_transactions_path(q: "Milk")
    assert_select "##{dom_id(transaction)}"
    get bank_transactions_path(q: "amount_cents")
    assert_select ".empty-state", /Nothing matches that search/
  end

  test "a refund picker offers recent charges and copies their parts on save" do
    charge = bank_transactions(:kroger)
    charge.split!(slices: split_params, by: users(:member))
    refund = budgets(:smiths).bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-refund-web",
      amount_cents: -charge.amount_cents, status: "sent", counterparty_name: charge.payee, occurred_at: Time.current, occurred_on: Date.current)
    get new_transaction_split_path(refund)
    assert_select "select[name=refund_of_id] option[value=?][data-slices]", charge.id.to_s
    post transaction_splits_path(refund), params: { refund_of_id: charge.id }
    assert_redirected_to root_path
    refund.reload
    assert_equal charge.id, refund.refund_of_id
    assert_equal charge.slices.map(&:category_id), refund.slices.map(&:category_id)
    assert_equal [ 6173, 6172 ], refund.slices.map(&:amount_cents)
    get bank_transaction_path(refund)
    assert_select "a[href=?]", bank_transaction_path(charge), text: charge.payee
  end

  test "a partial refund copies the full breakdown, then trims the parts by hand" do
    charge = bank_transactions(:kroger)
    charge.split!(slices: split_params, by: users(:member))
    refund = budgets(:smiths).bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-partial-refund-web",
      amount_cents: 5000, status: "sent", counterparty_name: charge.payee, occurred_at: Time.current, occurred_on: Date.current)
    get new_transaction_split_path(refund)
    assert_select "select[name=refund_of_id] option[value=?][data-slices]", charge.id.to_s
    post transaction_splits_path(refund), params: { slices: web_slices, refund_of_id: charge.id, add_slice: "1" }
    assert_response :unprocessable_content
    assert_select "select[name=refund_of_id] option[value=?][selected]", charge.id.to_s
    trimmed = web_slices.map { |part| part.merge(amount_cents: Money.format_plain(part[:amount_cents].to_i / 2.0)) }
    trimmed.first[:amount_cents] = "30"
    trimmed.last[:amount_cents] = "20"
    post transaction_splits_path(refund), params: { slices: trimmed, refund_of_id: charge.id }
    assert_redirected_to root_path
    refund.reload
    assert_equal charge.id, refund.refund_of_id
    assert_equal [ categories(:groceries), categories(:savings) ], refund.slices.map(&:category)
    assert_equal [ "Food", nil ], refund.slices.map(&:note)
    assert_equal charge.slices.first.items, refund.slices.first.items
    assert_equal [ 3000, 2000 ], refund.slices.map(&:amount_cents)
  end

  test "a split marks a mixed payee, removes its rule and Rules can forget it" do
    transaction = bank_transactions(:kroger)
    transaction.file!(as: "category", category: categories(:groceries), by: users(:member))
    rule = FilingRule.learn(transaction, by: users(:member))
    transaction.split!(slices: split_params, by: users(:member))
    assert_not budgets(:smiths).filing_rules.exists?(id: rule.id)
    get filing_rules_path
    assert_select "h2", text: /Places that sell different kinds of things/
    marker = budgets(:smiths).mixed_payees.sole
    assert_select "##{dom_id(marker)}", /kroger/
    delete mixed_payee_path(marker)
    assert_redirected_to filing_rules_path
    assert_not budgets(:smiths).mixed_payees.exists?(id: marker.id)
  end

  test "a mixed payee can be marked by hand; manual filing works but remembering is ignored" do
    transaction = bank_transactions(:kroger)
    post transaction_mixed_payee_path(transaction)
    assert_redirected_to bank_transaction_path(transaction)
    assert transaction.reload.mixed_payee
    post transaction_filing_path(transaction), params: { as: "category", category_id: categories(:groceries).id, remember: "1" }
    assert_redirected_to root_path
    assert_equal categories(:groceries), transaction.reload.single_category
    assert_empty budgets(:smiths).filing_rules
    assert_match /remembering was ignored/, flash[:notice]
    post transaction_filing_path(transaction), params: { to: "income" }
    assert_equal "income", transaction.reload.filed_as
    assert_empty transaction.slices
  end

  test "another budget's transaction and category are 404s" do
    post transaction_splits_path(bank_transactions(:joneses_secret)), params: { slices: web_slices }
    assert_response :not_found
    assert_nil bank_transactions(:joneses_secret).reload.filed_as
    post transaction_splits_path(bank_transactions(:kroger)), params: { slices: [ { category_id: categories(:joneses_payroll).id, amount_cents: -12345 } ] }
    assert_response :unprocessable_content
    assert_nil bank_transactions(:kroger).reload.filed_as
  end

  test "a split filed from the tray answers with a refresh, not a page inside the sheet" do
    transaction = bank_transactions(:kroger)
    post transaction_splits_path(transaction), params: { slices: web_slices },
         headers: { "Turbo-Frame" => "split_editor", "Accept" => "text/vnd.turbo-stream.html, text/html" }
    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action=refresh]"
    assert_select "turbo-stream[action=prepend][target=flash]", text: /Filed Kroger/
    assert transaction.reload.split?
  end

  test "the tray's editor closes with a button; the page's editor saves and leaves at the top" do
    transaction = bank_transactions(:kroger)
    get new_transaction_split_path(transaction), headers: { "Turbo-Frame" => "split_editor" }
    assert_select "form.split-editor:not([data-turbo-frame])"
    assert_select "button[data-action='filing#closeSplitEditor']", text: "Never mind"

    get new_transaction_split_path(transaction, return_to: "transaction")
    assert_select "form.split-editor[data-turbo-frame=_top]"
    assert_select "a[data-turbo-frame=_top][href=?]", bank_transaction_path(transaction), text: "Never mind"
  end

  test "what's left to divide reads the same way for money out and money in" do
    get new_transaction_split_path(bank_transactions(:kroger))
    assert_select "[data-splits-target=remainder]", "$123.45 left to divide."
  end

  test "saving the editor just as it opened changes nothing, however often" do
    transaction = bank_transactions(:kroger)
    parts = split_params
    parts.first[:items] << { name: "Bread" } # no amount
    transaction.split!(slices: parts, by: users(:member))
    before = transaction.slices.map { [ _1.category_id, _1.amount_cents, _1.note, _1.items ] }
    2.times do
      get edit_transaction_split_path(transaction)
      patch transaction_splits_path(transaction), params: editor_fields
      assert_response :redirect
      assert_equal before, transaction.reload.slices.map { [ _1.category_id, _1.amount_cents, _1.note, _1.items ] }
    end
  end

  test "changing a refund's parts keeps its link to a purchase too old to suggest" do
    charge = bank_transactions(:kroger)
    charge.split!(slices: split_params, by: users(:member))
    refund = refund_of(charge)
    refund.split!(slices: [ { category: categories(:groceries), amount_cents: 2500 } ], refund_of: charge)
    charge.update!(occurred_on: 200.days.ago.to_date)
    assert_empty refund.return_candidates

    get edit_transaction_split_path(refund)
    assert_select "select[name=refund_of_id] option[selected][value=?]", charge.id.to_s
    fields = editor_fields
    patch transaction_splits_path(refund), params: fields.merge("slices[0][note]" => "Milk back")
    assert_equal [ charge, "Milk back" ], refund.reload.then { [ _1.refund_of, _1.slices.sole.note ] }

    # A form without the picker leaves the link alone; "Not a refund" clears it.
    patch transaction_splits_path(refund), params: fields.except("refund_of_id")
    assert_equal charge, refund.reload.refund_of
    patch transaction_splits_path(refund), params: fields.merge("refund_of_id" => "")
    assert_nil refund.reload.refund_of
  end

  test "a payee that's only a number can be split and marked" do
    transaction = bank_transactions(:kroger)
    transaction.update!(counterparty_name: "#4471")
    post transaction_splits_path(transaction), params: { slices: web_slices }
    assert_redirected_to root_path
    assert transaction.reload.split?
    budgets(:smiths).mixed_payees.sole.forget!

    post transaction_mixed_payee_path(transaction)
    assert_redirected_to bank_transaction_path(transaction)
    assert_equal "#4471", budgets(:smiths).mixed_payees.sole.match
  end

  test "putting an ordinary filing back in the tray leaves no split draft" do
    transaction = bank_transactions(:kroger)
    transaction.file!(as: "category", category: categories(:groceries), by: users(:member))
    delete transaction_filing_path(transaction)
    assert_empty transaction.reload.slices
    get root_path
    assert_select "##{dom_id(transaction)}"
    assert_select "##{dom_id(transaction)} .status-chip", 0
    get bank_transaction_path(transaction)
    assert_select "h2", text: /The parts/, count: 0
  end

  test "cash in the tray isn't offered a split, even after it was filed" do
    entry = { direction: "out", amount: "8", payee: "Lunch", occurred_on: (Date.current - 2).to_s }
    post cash_transactions_path, params: { cash_entry: entry.merge(to: "category-#{categories(:groceries).id}") }
    cash = budgets(:smiths).bank_transactions.find_by!(counterparty_name: "Lunch")
    patch cash_transaction_path(cash), params: { cash_entry: entry.merge(amount: "9", to: "") }
    assert_empty cash.reload.slices
    get root_path
    assert_select "##{dom_id(cash)}:not([data-split-url])"
    assert_select "##{dom_id(cash)} .status-chip", 0
  end

  test "a part under a category off the plan keeps it when something else changes" do
    transaction = bank_transactions(:kroger)
    transaction.split!(slices: split_params, by: users(:member))
    groceries = categories(:groceries)
    groceries.plan_changes.destroy_all # in no month's plan
    get edit_transaction_split_path(transaction)
    assert_select "select[name='slices[0][category_id]'] option[selected][value=?]", groceries.id.to_s, text: "Groceries (not in the plan)"
    assert_select "select[name='slices[1][category_id]'] option[value=?]", groceries.id.to_s, count: 0
    patch transaction_splits_path(transaction), params: editor_fields.merge("slices[0][note]" => "Dinner")
    assert_equal [ groceries, "Dinner" ], transaction.reload.slices.first.then { [ _1.category, _1.note ] }
  end

  test "a filing with one part opens with its note and receipt items, and keeps them" do
    transaction = bank_transactions(:kroger)
    transaction.split!(slices: [ { category: categories(:groceries), amount_cents: -12_345, note: "Food", items: [ { name: "Milk", amount_cents: -300 } ] } ])
    get edit_transaction_split_path(transaction)
    patch transaction_splits_path(transaction), params: editor_fields
    assert_equal [ "Food", [ { "name" => "Milk", "amount_cents" => -300 } ] ], transaction.reload.slices.sole.then { [ _1.note, _1.items ] }
  end
end
