require "test_helper"
require "turbo/broadcastable/test_helper"

class NotifierTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include Turbo::Broadcastable::TestHelper

  setup do
    @member = users(:member)
    @admin = users(:admin)
    @smiths = budgets(:smiths)
  end

  def add_device(user, name = "one")
    user.push_subscriptions.create!(endpoint: "https://fcm.googleapis.com/fcm/send/#{name}", **push_keys)
  end

  def queued_pushes
    enqueued_jobs.select { |job| job["job_class"] == "SendPushJob" }
  end

  def payload_of(job) = JSON.parse(job["arguments"].second)

  test "toasts open tabs and queues a push per device, named for the budget" do
    add_device(@member, "phone")
    add_device(@member, "laptop")
    assert_turbo_stream_broadcasts [ @member, :notifications ], count: 1 do
      Notifier.notify(@member, category: "new_transactions", title: "Kroger: $123.45 is waiting to be sorted", body: "Drag it where it goes.",
                               path: "/activity", budget: @smiths, tag: "sort-5-1")
    end
    assert_equal 2, queued_pushes.size
    payload = payload_of(queued_pushes.first)
    assert_equal "The Smiths", payload["title"]
    assert_equal "Kroger: $123.45 is waiting to be sorted Drag it where it goes.", payload["body"]
    assert_equal "/activity?budget=#{@smiths.id}", payload["path"]
    assert_equal "sort-5-1", payload["tag"]
    options = queued_pushes.first["arguments"].last
    assert_equal "normal", options["urgency"]
    assert_equal "sort-5-1", options["topic"]

    clear_enqueued_jobs
    Notifier.notify(@member, category: "bank_problems", title: "Broken", path: "/banks", budget: @smiths, tag: "t", urgent: true)
    assert_equal %w[high high], queued_pushes.map { |job| job["arguments"].last["urgency"] }, "urgent ones ask the phone to wake"
  end

  test "the toast says whether it may buzz, for browsers without push" do
    assert_turbo_stream_broadcasts [ @member, :notifications ], count: 1 do
      Notifier.notify(@member, category: "over_plan", title: "Groceries is over", path: "/", budget: @smiths, tag: "over-1")
    end
    assert_includes capture_turbo_stream_broadcasts([ @member, :notifications ]).last.to_html, 'data-toast-alert-value="true"'

    @member.notification_preferences.create!(category: "over_plan", push: false)
    @member.notification_preferences.reload
    Notifier.notify(@member, category: "over_plan", title: "Groceries is over", path: "/", budget: @smiths, tag: "over-1")
    assert_includes capture_turbo_stream_broadcasts([ @member, :notifications ]).last.to_html, 'data-toast-alert-value="false"'
  end

  test "no devices, no pushes" do
    Notifier.notify(@member, category: "over_plan", title: "Groceries is over", path: "/", budget: @smiths, tag: "over-1")
    assert_empty queued_pushes
  end

  test "links stay on this site and switch budget" do
    assert_equal "/?budget=#{@smiths.id}", Notifier.link("https://evil.example/", @smiths)
    assert_equal "/?budget=#{@smiths.id}", Notifier.link("//evil.example/", @smiths)
    assert_equal "/activity?view=unsorted&budget=#{@smiths.id}", Notifier.link("/activity?view=unsorted", @smiths)
    assert_equal "/plan", Notifier.link("/plan", nil)
  end

  test "long tags become valid topics" do
    assert_equal "sort-12-3", Notifier.topic("sort-12-3")
    assert_match(/\A\h{32}\z/, Notifier.topic("over-groceries-1-2-3-4-5-6-7-8-9-10-11-12"))
    assert_nil Notifier.topic("")
  end

  test "after a refresh, everyone hears what's waiting, and a category over the plan once a month" do
    add_device(@member)
    add_device(@admin, "admin")
    kroger = bank_transactions(:kroger)
    BudgetAlerts.new(@smiths).after_import([ kroger ])
    assert_equal [ "Kroger #512: $123.45 is waiting to be sorted" ] * 2, queued_pushes.map { payload_of(_1)["body"] }

    clear_enqueued_jobs
    kroger.update!(amount_cents: -90_000)
    kroger.file!(as: "category", category: categories(:groceries), by: @member)
    2.times { BudgetAlerts.new(@smiths).after_filing }
    assert_equal [ "Groceries is over the plan for #{Date.current.strftime('%B')} $900.00 spent of $800.00." ] * 2,
                 queued_pushes.map { payload_of(_1)["body"] }
  end

  test "a change by someone reaches the others on the budget, never the person who made it" do
    add_device(@member)
    admin_device = add_device(@admin, "admin")
    [ @member, @admin ].each { _1.notification_preferences.create!(category: "budget_changes", push: true) } # off unless chosen
    @smiths.notify_members(except: @member, category: "budget_changes", title: "Member User changed Rent", path: "/plan", tag: "plan")
    assert_equal [ admin_device.id ], queued_pushes.map { _1["arguments"].first }
  end

  test "a notification that can't be queued doesn't break the change that caused it" do
    add_device(@member)
    original = Notifier.method(:push_payload)
    Notifier.define_singleton_method(:push_payload) { |*| raise "boom" }
    assert_nothing_raised do
      Notifier.notify(@member, category: "over_plan", title: "x", path: "/", budget: @smiths, tag: "x")
    end
  ensure
    Notifier.define_singleton_method(:push_payload, original)
  end
end
