require "rails_helper"

RSpec.describe AmountFormatter do
  {
    0 => "0.00",
    1 => "0.01",
    10 => "0.10",
    105 => "1.05",
    1_999 => "19.99",
    2_000 => "20.00",
    3_674_875 => "36748.75",
    AmountParser::MAX_CENTS => "21474836.47"
  }.each do |cents, dollars|
    it "formats #{cents} as #{dollars}" do
      expect(described_class.to_dollars(cents)).to eq(dollars)
    end
  end
end
