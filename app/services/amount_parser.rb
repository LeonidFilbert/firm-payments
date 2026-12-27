# Turns a dollar amount string such as "1200.75" into integer cents. Works on the
# digits as text, so no Float is involved at any point.
module AmountParser
  class InvalidAmount < StandardError; end

  # Digits, optionally a dot and one or two digits, no leading zeros unless the
  # integer part is a single zero, no sign, no spaces, no exponent.
  FORMAT = /\A(0|[1-9]\d*)(\.\d{1,2})?\z/
  MAX_CENTS = 2**31 - 1 # amount_cents and balance_cents are 4-byte INTEGERs
  MAX_DOLLAR_DIGITS = (MAX_CENTS / 100).to_s.size

  def self.to_cents(value)
    unless value.is_a?(String) && value.valid_encoding? && value.match?(FORMAT)
      raise InvalidAmount, "must be a decimal string with at most 2 decimal places and no leading zeros"
    end

    dollars, fraction = value.split(".")
    # Size first, arithmetic second: converting millions of untrusted digits takes seconds.
    raise InvalidAmount, "is too large" if dollars.size > MAX_DOLLAR_DIGITS

    cents = (dollars + fraction.to_s.ljust(2, "0")).to_i

    raise InvalidAmount, "must be greater than zero" if cents.zero?
    raise InvalidAmount, "is too large" if cents > MAX_CENTS

    cents
  end
end
