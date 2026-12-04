# The one way to tell someone something happened. Every notification goes
# through here:
#
#   Notifier.notify(user, category: "new_transactions", title: "3 new transactions to sort",
#                   body: nil, path: "/", budget: budget, tag: "sort-4", urgent: false)
#
# - toast: an in-page notice in any tab the person has open (Turbo stream
#   on [user, :notifications]). Always. In a browser that can't get pushes
#   but allows notifications, a tab in the background also shows it as a
#   system notification, under the same rules as a push.
# - push: a SendPushJob for each device they've subscribed, if they want
#   pushes for this category, haven't paused them, and it isn't their
#   quiet hours (on the budget's clock). Urgent ones (a request that
#   waits on their answer) ignore quiet hours, not a pause.
# - email: NotificationMailer, if they want email for this category and
#   the server can send mail. Quiet hours don't apply: email doesn't buzz.
#
# `title` is the headline, `body` an optional second line. The push shows
# the budget's name as its title, so someone in two budgets knows
# which one it's about, and its link carries ?budget= so a tap switches
# to it. Only members of `budget` are ever told about its money.
module Notifier
  TITLE_MAX = 200
  BODY_MAX = 600
  TTL = 12.hours

  module_function

  # `ttl`: how long a push may wait for a phone that's off (a reminder is
  # worthless once its event has started).
  def notify(user, category:, title:, path:, budget:, tag:, body: nil, urgent: false, now: Time.current, ttl: TTL)
    return if user.nil?

    preference = user.notification_preference(category) # raises on an unknown category
    note = Note.new(category: preference.category, title: title.to_s.squish.truncate(TITLE_MAX), body: body.to_s.squish.truncate(BODY_MAX).presence,
                    path: link(path, budget), budget: budget, tag: tag.to_s, urgent: urgent,
                    ttl: ttl.to_i.clamp(60, TTL.to_i))
    alert = push?(user, preference, note, now)
    toast(user, note, alert: alert)
    push(user, note) if alert
    email(user, note) if preference.email && AppSettings.smtp_configured?
    note
  end

  def push?(user, preference, note, now)
    return false unless preference.push
    return false if user.notifications_paused?(now)

    note.urgent || !user.quiet_at?(now.in_time_zone(note.budget&.zone || Time.zone))
  end

  Note = Struct.new(:category, :title, :body, :path, :budget, :tag, :urgent, :ttl, keyword_init: true) do
    # "Sam added you to Church. It clashes with Work: accept or decline."
    def text = [ title, body ].compact.join(" ")
  end

  # `alert`: whether this update may buzz (the push rule above). A browser
  # without push (Brave on a computer, say) then shows it as a system
  # notification from the open tab instead (toast_controller.js).
  def toast(user, note, alert: false)
    Turbo::StreamsChannel.broadcast_append_to(
      user, :notifications,
      target: "notifications", partial: "shared/notification",
      locals: { title: note.budget&.name.presence || AppSettings.app_name, body: note.text, tag: note.tag, path: note.path, alert: alert }
    )
  rescue StandardError => error
    Rails.logger.warn("Notification toast failed: #{error.class}: #{error.message}")
  end

  def push(user, note)
    subscriptions = user.push_subscriptions.pluck(:id)
    return if subscriptions.empty?

    payload = push_payload(note)
    subscriptions.each do |id|
      SendPushJob.perform_later(id, payload, ttl: note.ttl || TTL.to_i, urgency: note.urgent ? "high" : "normal", topic: topic(note.tag))
    end
  rescue StandardError => error
    Rails.logger.warn("Queueing pushes failed: #{error.class}: #{error.message}")
  end

  def email(user, note)
    NotificationMailer.update(user, category: note.category, title: note.title, body: note.body,
                                    path: note.path, budget: note.budget).deliver_later
  rescue StandardError => error
    Rails.logger.warn("Queueing a notification email failed: #{error.class}: #{error.message}")
  end

  # What the service worker shows (app/views/pwa/service-worker.js.erb).
  def push_payload(note)
    JSON.generate(
      title: note.budget&.name.presence || AppSettings.app_name,
      body: note.text,
      path: note.path,
      tag: note.tag,
      icon: "/icon-192.png",
      badge: "/badge-96.png"
    )
  end

  # A same-origin path that also switches to the budget on open.
  def link(path, budget)
    path = path.to_s
    path = "/" unless path.start_with?("/") && !path.start_with?("//") && !path.include?("\\")
    return path unless budget

    "#{path}#{path.include?('?') ? '&' : '?'}budget=#{budget.id}"
  end

  # A newer push with the same topic replaces one still waiting on the push
  # service (a phone that's off). Topics are at most 32 URL-safe characters.
  def topic(tag)
    return if tag.blank?

    tag.match?(/\A[A-Za-z0-9_-]{1,32}\z/) ? tag : Digest::SHA256.hexdigest(tag)[0, 32]
  end
end
