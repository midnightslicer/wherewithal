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

  # For a form's box: "1249.50", "120".
  def format_plain(cents)
    return "" if cents.nil?

    (cents % 100).zero? ? (cents / 100).to_s : format("%.2f", cents / 100.0)
  end
end
