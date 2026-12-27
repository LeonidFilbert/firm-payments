# The inverse of AmountParser: integer cents to a dollar string such as "1200.75".
module AmountFormatter
  def self.to_dollars(cents)
    format("%d.%02d", *cents.divmod(100))
  end
end
