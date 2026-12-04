module ApplicationHelper
  # The app's name, for titles and the nav. AppSettings will take this over
  # (an admin can rename the app at setup) once settings are ported.
  def app_name
    "Wherewithal"
  end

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

  # Money is whole cents: "$24.99", or "$25" when there are none.
  def money(cents)
    number_to_currency(cents / 100.0, precision: (cents % 100).zero? ? 0 : 2)
  end

  # "Sarah's", "James'".
  def possessive(name)
    name.end_with?("s") ? "#{name}'" : "#{name}'s"
  end

  # The app's main pages, for the top nav (desktop) and the tab bar (phone):
  # [label, icon, path, current?]. Home is the brand on desktop. Keep it to
  # three or four.
  def nav_pages
    [
      [ "Home", :house, root_path, current_page?(root_path) ]
    ]
  end
end
