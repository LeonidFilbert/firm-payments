require "rails_helper"

RSpec.describe "POST /bulk_payments", type: :request do
  # The three firms and the sample request from the brief.
  let!(:pinecrest) { Firm.create!(name: "Pinecrest CPA Group", balance_cents: 5_000_000, uuid: "3f1c9a2e-7b4d-4c1e-9a55-2d8e6f0b7c41") }
  let!(:lopez) { Firm.create!(name: "Lopez Bookkeeping", balance_cents: 50_000, uuid: "8b2e4c71-0d3a-4f6e-b1c9-5a7d2e9f4c10") }
  let!(:nair) { Firm.create!(name: "Nair Tax Services", balance_cents: 200_000, uuid: "e5f18b3c-2a9d-4c07-8e6b-1d4a7f9c3b25") }

  let(:sample_payments) do
    [
      { amount: "6250", payee_firm_uuid: nair.uuid, description: "Overflow returns, August 2026" },
      { amount: "5800.5", payee_firm_uuid: nair.uuid, description: "Amended returns, August 2026" },
      { amount: "1200.75", payee_firm_uuid: lopez.uuid, description: "Bookkeeping cleanup, 3 clients" }
    ]
  end

  def pay(payments, payer: pinecrest.uuid)
    post "/bulk_payments", params: { payer_firm_uuid: payer, payments: }, as: :json
  end

  def balances = [ pinecrest, lopez, nair ].map { |firm| firm.reload.balance_cents }

  def expect_denied(error)
    expect(response).to have_http_status(422)
    expect(response.parsed_body).to eq("error" => error)
    expect(balances).to eq([ 5_000_000, 50_000, 200_000 ])
    expect(Payment.count).to eq(0)
  end

  it "processes the golden case from the brief" do
    pay(sample_payments)

    expect(response).to have_http_status(201)
    expect(balances).to eq([ 3_674_875, 170_075, 1_405_050 ])

    payments = Payment.order(:id)
    expect(response.parsed_body).to eq("payment_ids" => payments.map(&:id), "payer_balance" => "36748.75")
    expect(payments.pluck(:payer_firm_id, :payee_firm_id, :amount_cents, :description)).to eq([
      [ pinecrest.id, nair.id, 625_000, "Overflow returns, August 2026" ],
      [ pinecrest.id, nair.id, 580_050, "Amended returns, August 2026" ],
      [ pinecrest.id, lopez.id, 120_075, "Bookkeeping cleanup, 3 clients" ]
    ])
  end

  it "denies the whole request when the payer can't cover the total" do
    pay([ *sample_payments, { amount: "36748.76", payee_firm_uuid: lopez.uuid, description: "One cent too much" } ])
    expect_denied("insufficient funds")
  end

  it "denies an unknown payer and names it" do
    unknown = SecureRandom.uuid
    pay(sample_payments, payer: unknown)
    expect_denied("unknown firm: #{unknown}")
  end

  it "denies an unknown payee and names it" do
    unknown = SecureRandom.uuid
    pay([ *sample_payments, { amount: "1", payee_firm_uuid: unknown, description: "Typo" } ])
    expect_denied("unknown firm: #{unknown}")
  end

  it "denies an amount sent as a JSON number" do
    pay([ *sample_payments, { amount: 300, payee_firm_uuid: lopez.uuid, description: "Number" } ])
    expect_denied("payments[3].amount must be a decimal string with at most 2 decimal places and no leading zeros")
  end

  it "denies an entry that isn't an object instead of skipping it" do
    pay([ *sample_payments, "not a payment" ])
    expect_denied("payments[3] must be an object")
  end

  it "denies a null entry instead of dropping it" do
    body = { payer_firm_uuid: pinecrest.uuid, payments: [ nil, sample_payments.first ] }.to_json
    post "/bulk_payments", params: body, headers: { "CONTENT_TYPE" => "application/json" }
    expect_denied("payments[0] must be an object")
  end

  it "names the entry when every entry is null" do
    body = { payer_firm_uuid: pinecrest.uuid, payments: [ nil ] }.to_json
    post "/bulk_payments", params: body, headers: { "CONTENT_TYPE" => "application/json" }
    expect_denied("payments[0] must be an object")
  end

  { "{}" => "payer_firm_uuid must be a uuid", "[]" => "body must be a JSON object", "null" => "body must be a JSON object" }.each do |body, error|
    it "denies the body #{body}" do
      post "/bulk_payments", params: body, headers: { "CONTENT_TYPE" => "application/json" }
      expect_denied(error)
    end
  end

  # Rails also parses application/json, for its request log, so cover both content types.
  [ [ "{", "application/json" ], [ "{", "text/plain" ], [ "", "application/json" ] ].each do |body, content_type|
    it "answers 400 with no body to #{body.inspect} sent as #{content_type}" do
      post "/bulk_payments", params: body, headers: { "CONTENT_TYPE" => content_type }

      expect(response).to have_http_status(400)
      expect(response.body).to be_empty
      expect(balances).to eq([ 5_000_000, 50_000, 200_000 ])
      expect(Payment.count).to eq(0)
    end
  end

  it "accepts valid JSON whatever the content type says" do
    body = { payer_firm_uuid: pinecrest.uuid, payments: sample_payments }.to_json
    post "/bulk_payments", params: body, headers: { "CONTENT_TYPE" => "text/plain" }

    expect(response).to have_http_status(201)
    expect(balances).to eq([ 3_674_875, 170_075, 1_405_050 ])
  end
end
