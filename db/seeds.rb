# The three firms from the brief's sample request. Re-running resets their balances.
[
  { name: "Pinecrest CPA Group", balance_cents: 5_000_000, uuid: "3f1c9a2e-7b4d-4c1e-9a55-2d8e6f0b7c41" },
  { name: "Lopez Bookkeeping", balance_cents: 50_000, uuid: "8b2e4c71-0d3a-4f6e-b1c9-5a7d2e9f4c10" },
  { name: "Nair Tax Services", balance_cents: 200_000, uuid: "e5f18b3c-2a9d-4c07-8e6b-1d4a7f9c3b25" }
].each do |attributes|
  Firm.find_or_initialize_by(uuid: attributes[:uuid]).update!(attributes)
end
