module ApplicationHelper
  # Returns white or near-black depending on the luminance of a hex color,
  # used to keep text legible on colored accents (exposed as --user-fg).
  def contrast_color(hex)
    hex = hex.to_s.sub("#", "")
    return "#ffffff" if hex.length != 6

    r = hex[0, 2].to_i(16)
    g = hex[2, 2].to_i(16)
    b = hex[4, 2].to_i(16)
    luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0
    luminance > 0.55 ? "#111827" : "#ffffff"
  rescue StandardError
    "#ffffff"
  end

  # One or two letters for the avatar disc on a person card.
  def initials(name)
    parts = name.to_s.split(/[\s_-]+/).reject(&:empty?)
    return "?" if parts.empty?

    parts.first(2).map { |part| part[0] }.join.upcase
  end

  # What goes inside a .person-avatar disc: their photo, else initials.
  def avatar_content(user)
    user.avatar_saved? ? photo_tag(user.avatar) : initials(user.full_name)
  end

  # A stored photo (SmallPhoto) as an <img>. The signed link is made once
  # per page however many times the same face shows.
  def photo_tag(attachment)
    (@photo_tags ||= {})[attachment.blob_id] ||=
      image_tag(rails_blob_path(attachment, only_path: true), alt: "", loading: "lazy", decoding: "async")
  end

  # Money is whole cents: "$24.99", or "$25" when there are none. Negative
  # amounts keep their sign ("-$12"); pass `abs: true` to drop it.
  def money(cents, abs: false)
    cents = cents.to_i
    Money.format(abs ? cents.abs : cents)
  end

  # Money in green with a +, money out red with a −: how a transaction reads.
  def signed_money(cents)
    if cents.positive?
      tag.span("+#{money(cents)}", class: "amount amount-in")
    elsif cents.negative?
      tag.span("\u2212#{money(cents, abs: true)}", class: "amount amount-out") # a true minus sign, as wide as the plus
    else
      tag.span(money(0), class: "amount")
    end
  end

  def split_amount_value(value, abs: false)
    value = value.abs if abs && value.is_a?(Integer)
    value.is_a?(Integer) ? Money.format_plain(value) : value.to_s
  end

  def remainder_text(sum, total)
    # Parts share the charge's sign, so compare sizes (money out is negative).
    left = total.to_i.abs - sum.to_i.abs
    return "Adds up exactly." if left.zero?

    "#{money(left.abs)} #{left.positive? ? 'left to divide' : 'too much'}."
  end

  # "Sarah's", "James'".
  def possessive(name)
    name.end_with?("s") ? "#{name}'" : "#{name}'s"
  end

  # The app's main pages, for the top nav (desktop) and the tab bar (phone):
  # [label, icon, path, current?]. Home is the brand on desktop. Keep it to
  # three or four.
  def nav_pages
    return [] unless current_budget

    [
      [ "Month", :wallet, root_path, current_page?(root_path) ],
      [ "Plan", :list, plan_path, request.path.start_with?("/plan", "/categories", "/income") ],
      [ "Activity", :receipt, bank_transactions_path, request.path.start_with?("/activity", "/rules") ]
    ]
  end
end
