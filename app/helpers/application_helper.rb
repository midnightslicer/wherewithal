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

  # <link rel=modulepreload> for the files a script imports as it starts.
  # esbuild (--splitting) keeps what the scripts share, Turbo and Stimulus
  # above all, in files of its own, which change far less often than ours;
  # their names are in the script's imports. Kept by its digest.
  MODULE_IMPORTS = Concurrent::Map.new

  def module_preload_tags(script)
    asset = Rails.application.assets.load_path.find(script) or return # not built (npm run build)
    chunks = MODULE_IMPORTS.compute_if_absent(asset.digest) do
      asset.content(encoding: "UTF-8").scan(%r{(?:from|import)\s*"\./([\w.-]+\.digested\.js)"}).flatten.uniq.freeze
    end
    safe_join(chunks.map { |chunk| preload_link_tag(chunk, type: "module") }, "\n")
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

  # A stored photo (SmallPhoto) as an <img>, from PhotosController, which lets
  # the browser keep it. The signed link is made once per page however many
  # times the same face shows, and from the blob's id alone (what
  # blob.signed_id gives), so nobody's photo costs a look at its blob.
  def photo_tag(attachment)
    (@photo_tags ||= {})[attachment.blob_id] ||=
      image_tag(photo_path(ActiveStorage.verifier.generate(attachment.blob_id, purpose: :blob_id)), alt: "", loading: "lazy", decoding: "async")
  end

  # "Dec 04". A list shows the same few days on row after row, and looking
  # the format up costs more than the rest of the row's text.
  def short_date(date)
    (@short_dates ||= {})[date] ||= l(date, format: :short)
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
