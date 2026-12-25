# Turns a dollar amount string such as "1200.75" into integer cents. Works on the
# digits as text, so no Float is involved at any point.
module AmountParser
  class InvalidAmount < StandardError; end

  FORMAT = /\A\d+(\.\d{1,2})?\z/
  MAX_CENTS = 2**31 - 1 # amount_cents is a 4-byte INTEGER

  def self.to_cents(value)
    unless value.is_a?(String) && value.valid_encoding? && value.match?(FORMAT)
      raise InvalidAmount, "must be a decimal string with at most 2 decimal places"
    end

    dollars, fraction = value.split(".")
    cents = (dollars + fraction.to_s.ljust(2, "0")).to_i

    raise InvalidAmount, "must be greater than zero" if cents.zero?
    raise InvalidAmount, "is too large" if cents > MAX_CENTS

    cents
  end
end
