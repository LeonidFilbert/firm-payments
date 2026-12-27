require "rails_helper"

RSpec.describe AmountParser do
  describe ".to_cents" do
    {
      "1200.75" => 120_075,
      "300" => 30_000,
      "5800.5" => 580_050,
      "300.00" => 30_000,
      "0.01" => 1,
      "0.1" => 10,
      "0.10" => 10,
      "0.50" => 50,
      "10" => 1_000,
      "1.05" => 105,
      "19.99" => 1_999, # (19.99 * 100).to_i is 1998 with floats
      "1.15" => 115, # (1.15 * 100).to_i is 114 with floats
      "21474836.47" => 2_147_483_647 # largest value the column holds
    }.each do |input, cents|
      it "parses #{input.inspect} as #{cents}" do
        expect(described_class.to_cents(input)).to eq(cents).and be_an(Integer)
      end

      it "gets #{cents} back after formatting it" do
        expect(described_class.to_cents(AmountFormatter.to_dollars(cents))).to eq(cents)
      end
    end

    malformed = "must be a decimal string with at most 2 decimal places and no leading zeros"
    zero = "must be greater than zero"
    too_large = "is too large"

    [
      [ "0", zero ],
      [ "0.0", zero ],
      [ "0.00", zero ],
      [ "21474836.48", too_large ],
      [ "21474837", too_large ],
      [ "9" * 100, too_large ],
      [ "007", malformed ],
      [ "00", malformed ],
      [ "00.50", malformed ],
      [ "01.50", malformed ],
      [ "1.234", malformed ],
      [ "1.000", malformed ],
      [ "-5", malformed ],
      [ "-0", malformed ],
      [ "+5", malformed ],
      [ "5.", malformed ],
      [ ".5", malformed ],
      [ ".", malformed ],
      [ "1.2.3", malformed ],
      [ "1,000", malformed ],
      [ "1,50", malformed ],
      [ "$5", malformed ],
      [ "1e3", malformed ],
      [ "0x10", malformed ],
      [ "1_000", malformed ],
      [ "NaN", malformed ],
      [ "Infinity", malformed ],
      [ "abc", malformed ],
      [ "", malformed ],
      [ " ", malformed ],
      [ " 5", malformed ],
      [ "5 ", malformed ],
      [ "5\n", malformed ],
      [ "5\n6", malformed ],
      [ "5\0", malformed ],
      [ "\u0665", malformed ], # Arabic-Indic digit five
      [ "5\xFF", malformed ], # invalid UTF-8
      [ nil, malformed ],
      [ 300, malformed ],
      [ 12.5, malformed ],
      [ true, malformed ],
      [ [ "5" ], malformed ],
      [ { "amount" => "5" }, malformed ]
    ].each do |input, message|
      it "rejects #{input.inspect}: #{message}" do
        expect { described_class.to_cents(input) }.to raise_error(described_class::InvalidAmount, message)
      end
    end

    it "rejects ten million digits without converting them" do
      amount = "9" * 10_000_000
      Timeout.timeout(1) do # converting them takes well over a second
        expect { described_class.to_cents(amount) }.to raise_error(described_class::InvalidAmount, too_large)
      end
    end
  end
end
