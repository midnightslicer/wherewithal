# Typed money in, integer cents out (Wishlists' Wish#price rules): "25",
# "$25.99", "1,200.50". Anything unreadable is nil, so the form can say so
# instead of quietly saving $0.
module Money
  module_function

  def parse(text)
    cleaned = text.to_s.delete("$,  ")
    return nil unless cleaned.match?(/\A\d+(\.\d{0,2})?\z|\A\.\d{1,2}\z/)

    (BigDecimal(cleaned.sub(/\A\./, "0.")) * 100).to_i
  end

  # Dollars from a bank's JSON (42.17, a multiple of 0.01) as cents; nil when
  # there's nothing, or nothing readable, there.
  def from_dollars(value)
    return nil if value.nil?

    (BigDecimal(value.to_s) * 100).round.to_i
  rescue ArgumentError
    nil
  end

  # For the page: "$1,249.50", "$120", "-$12.99". What number_to_currency
  # gives, at a twentieth of the cost: a page shows money a few hundred times.
  def format(cents)
    cents = cents.to_i
    dollars, rest = cents.abs.divmod(100)
    text = +"#{'-' if cents.negative?}$#{dollars.to_s.gsub(/\B(?=(\d{3})+\z)/, ',')}"
    text << Kernel.format(".%02d", rest) unless rest.zero?
    text
  end

  # For a form's box: "1249.50", "120".
  def format_plain(cents)
    return "" if cents.nil?

    (cents % 100).zero? ? (cents / 100).to_s : Kernel.format("%.2f", cents / 100.0)
  end
end
