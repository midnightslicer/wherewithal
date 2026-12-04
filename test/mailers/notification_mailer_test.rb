require "test_helper"

class NotificationMailerTest < ActionMailer::TestCase
  setup do
    @member = users(:member)
    @smiths = budgets(:smiths)
    Setting.set("app_url", "https://status.example.com")
  end

  def mail(**overrides)
    NotificationMailer.update(@member, category: "bank_problems", title: "Personal couldn't be read", body: "Paste a new token.",
                                       path: "/banks?budget=#{@smiths.id}", budget: @smiths, **overrides)
  end

  test "says what happened, links to it on the public address, and how to stop" do
    email = mail
    assert_equal [ @member.email ], email.to
    assert_equal "[The Smiths] Personal couldn't be read", email.subject
    html = email.html_part.body.to_s
    text = email.text_part.body.to_s
    [ html, text ].each do |part|
      assert_includes part, "Paste a new token."
      assert_includes part, "https://status.example.com/banks?budget=#{@smiths.id}"
      assert_includes part, "https://status.example.com/account/notifications"
      assert_match %r{https://status\.example\.com/notifications/unsubscribe/[\w=-]+}, part
      assert_includes part, "Bank connection problems"
    end
  end

  test "carries one-click unsubscribe headers" do
    email = mail
    assert_match %r{\A<https://status\.example\.com/notifications/unsubscribe/[\w=-]+>\z}, email["List-Unsubscribe"].value
    assert_equal "List-Unsubscribe=One-Click", email["List-Unsubscribe-Post"].value
  end

  test "user text is escaped in the HTML part" do
    assert_includes mail(title: "<script>x</script>").html_part.body.to_s, "&lt;script&gt;"
  end
end
