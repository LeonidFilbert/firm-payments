require "rails_helper"

RSpec.describe CreateBulkPayment do
  let!(:payer) { create_firm(100_00) }
  let!(:alice) { create_firm(5_00) }
  let!(:bob) { create_firm(0) }

  def create_firm(balance_cents)
    Firm.create!(name: "Firm", balance_cents:, uuid: SecureRandom.uuid)
  end

  def payment(payee, amount, description = "Referral fee")
    { "payee_firm_uuid" => payee.is_a?(Firm) ? payee.uuid : payee, "amount" => amount, "description" => description }
  end

  def pay(*payments, from: payer.uuid)
    described_class.call(payer_firm_uuid: from, payments:)
  end

  def state = [ Firm.order(:id).pluck(:id, :balance_cents), Payment.count ]

  def sql_during
    statements = []
    callback = ->(event) { statements << event.payload[:sql] unless event.payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    statements
  end

  def expect_denied(message, &request)
    before = state
    expect(&request).to raise_error(described_class::Denied, message)
    expect(state).to eq(before)
  end

  describe "a request the payer can afford" do
    it "debits the payer, credits each payee and records every payment" do
      result = pay(payment(alice, "10.50", "One"), payment(bob, "20", "Two"))

      expect([ payer, alice, bob ].map { |firm| firm.reload.balance_cents }).to eq([ 69_50, 15_50, 20_00 ])
      expect(result.payer_balance_cents).to eq(69_50)
      expect(Payment.find(result.payment_ids).map { |p| [ p.payer_firm_id, p.payee_firm_id, p.amount_cents, p.description ] }).to eq([
        [ payer.id, alice.id, 10_50, "One" ],
        [ payer.id, bob.id, 20_00, "Two" ]
      ])
    end

    it "folds two payments to one firm into one delta and keeps two rows" do
      result = pay(payment(alice, "1.10"), payment(alice, "2.20"))

      expect(alice.reload.balance_cents).to eq(8_30)
      expect(Payment.find(result.payment_ids).map(&:amount_cents)).to eq([ 1_10, 2_20 ])
    end

    it "can spend the balance to exactly zero" do
      expect(pay(payment(alice, "100")).payer_balance_cents).to eq(0)
    end

    it "can fill a payee to exactly the maximum balance" do
      nearly_full = create_firm(AmountParser::MAX_CENTS - 1)
      pay(payment(nearly_full, "0.01"))
      expect(nearly_full.reload.balance_cents).to eq(AmountParser::MAX_CENTS)
    end

    it "keeps descriptions exactly as sent, empty and untrimmed included" do
      result = pay(payment(alice, "1", ""), payment(alice, "1", "  fee "))
      expect(Payment.find(result.payment_ids).map(&:description)).to eq([ "", "  fee " ])
    end

    it "finds firms by uuid in any case, and folds the same payee across cases" do
      pay(payment(alice.uuid.upcase, "1"), payment(alice, "2"), from: payer.uuid.upcase)
      expect([ payer, alice ].map { |firm| firm.reload.balance_cents }).to eq([ 97_00, 8_00 ])
    end

    it "accepts the maximum number of payments" do
      result = pay(*Array.new(described_class::MAX_PAYMENTS) { payment(alice, "0.01") })

      expect(result.payment_ids.size).to eq(1000)
      expect(alice.reload.balance_cents).to eq(15_00)
    end

    it "locks in id order, in its own statement, before one update and one insert" do
      writes = sql_during { pay(payment(bob, "1"), payment(alice, "1")) }.grep(/firms|payments/)

      expect(writes).to match([
        /\ASELECT .*ORDER BY "firms"."id" ASC FOR NO KEY UPDATE\z/,
        /\AUPDATE firms/,
        /\AINSERT INTO "payments"/
      ])
    end
  end

  describe "denied by the database state" do
    # Each request here has a payee the update does credit, so there is a partial move to undo.
    it "denies everything when the payer can afford each payment but not the total" do
      expect_denied("insufficient funds") { pay(payment(alice, "60"), payment(bob, "40.01")) }
    end

    it "denies everything and names each payee that would go over the maximum balance" do
      full = [ create_firm(AmountParser::MAX_CENTS - 1), create_firm(AmountParser::MAX_CENTS) ]
      expect_denied("payee balance would exceed the maximum: #{full.map(&:uuid).join(', ')}") do
        pay(payment(alice, "1"), payment(full[0], "0.02"), payment(full[1], "0.01"))
      end
    end

    it "reports insufficient funds when the total and a payee's maximum are both exceeded" do
      nearly_full = create_firm(AmountParser::MAX_CENTS - 1)
      expect_denied("insufficient funds") { pay(payment(alice, "100"), payment(nearly_full, "0.02")) }
    end

    it "denies a total larger than an INTEGER can hold" do
      carol = create_firm(0)
      expect_denied("insufficient funds") { pay(payment(bob, "21474836.47"), payment(carol, "21474836.47")) }
    end

    it "names every unknown payee" do
      unknown = [ SecureRandom.uuid, SecureRandom.uuid ]
      expect_denied("unknown firm: #{unknown.join(', ')}") do
        pay(payment(alice, "1"), payment(unknown[0], "1"), payment(unknown[1], "1"))
      end
    end

    it "names an unknown payer" do
      unknown = SecureRandom.uuid
      expect_denied("unknown firm: #{unknown}") { pay(payment(alice, "1"), from: unknown) }
    end
  end

  describe "denied before any database call" do
    def expect_denied_without_sql(message, &request)
      statements = sql_during { expect(&request).to raise_error(described_class::Denied, message) }
      expect(statements).to be_empty
      expect(Payment.count).to eq(0)
    end

    it "denies a firm paying itself" do
      expect_denied_without_sql(/payments\[1\].*can't pay itself/) { pay(payment(alice, "1"), payment(payer, "1")) }
    end

    it "denies a firm paying itself in a different case" do
      expect_denied_without_sql(/can't pay itself/) { pay(payment(payer.uuid.upcase, "1")) }
    end

    it "denies more than the maximum number of payments" do
      payments = Array.new(described_class::MAX_PAYMENTS + 1) { payment(alice, "0.01") }
      expect_denied_without_sql("payments must have at most 1000 entries") { pay(*payments) }
    end

    it "denies an invalid amount and says which one" do
      expect_denied_without_sql(/\Apayments\[1\]\.amount must be a decimal string/) { pay(payment(alice, "1"), payment(bob, "1.234")) }
    end

    [ nil, [], {}, "x" ].each do |payments|
      it "denies payments: #{payments.inspect}" do
        expect_denied_without_sql("payments must be a non-empty list") do
          described_class.call(payer_firm_uuid: payer.uuid, payments:)
        end
      end
    end

    [ nil, "x" ].each do |entry|
      it "denies the entry #{entry.inspect}" do
        expect_denied_without_sql("payments[1] must be an object") { pay(payment(alice, "1"), entry) }
      end
    end

    [ nil, 1, "", "abc", "#{SecureRandom.uuid}\n", "\xFF" ].each do |uuid|
      it "denies the uuid #{uuid.inspect} for either side" do
        expect_denied_without_sql("payer_firm_uuid must be a uuid") { pay(payment(alice, "1"), from: uuid) }
        expect_denied_without_sql("payments[0].payee_firm_uuid must be a uuid") { pay(payment(uuid, "1")) }
      end
    end

    [ nil, 7, "a\0b", "\xFF" ].each do |description|
      it "denies the description #{description.inspect}" do
        expect_denied_without_sql("payments[0].description must be text") { pay(payment(alice, "1", description)) }
      end
    end
  end

  # Each thread has its own connection, so to Postgres they are separate app instances.
  describe "concurrent requests" do
    self.use_transactional_tests = false

    after do
      Payment.delete_all
      Firm.delete_all
    end

    def concurrently(*jobs)
      gate = Queue.new
      threads = jobs.map do |job|
        Thread.new { Firm.connection_pool.with_connection { gate.pop; job.call } }
      end
      gate.close
      threads.map(&:value)
    end

    def attempt(...)
      pay(...)
      :created
    rescue described_class::Denied
      :denied
    end

    # Uncached, or Rails would keep answering the poll with its first result.
    def blocking_another_session?
      Firm.uncached { Firm.connection.select_value(<<~SQL) }.positive?
        SELECT count(*) FROM pg_locks WHERE NOT granted AND pg_backend_pid() = ANY (pg_blocking_pids(pid))
      SQL
    end

    it "never spends the same money twice" do
      results = concurrently(*Array.new(4) { -> { attempt(payment(alice, "60")) } })

      expect(results.tally).to eq(created: 1, denied: 3)
      expect([ payer, alice ].map { |firm| firm.reload.balance_cents }).to eq([ 40_00, 65_00 ])
      expect(Payment.count).to eq(1)
    end

    it "does not deadlock when firms pay each other" do
      firms = [ payer, create_firm(100_00), create_firm(100_00), create_firm(100_00) ]
      jobs = firms.map do |from|
        others = (firms - [ from ]).reverse
        -> { Array.new(25) { attempt(*others.map { |firm| payment(firm, "0.01") }, from: from.uuid) } }
      end

      expect(concurrently(*jobs).flatten.tally).to eq(created: 100)
      expect(firms.map { |firm| firm.reload.balance_cents }).to all(eq(100_00))
    end

    it "sees a credit that commits while it waits for the lock" do
      request = nil
      Firm.transaction do
        Firm.where(id: payer.id).update_all("balance_cents = balance_cents + 5000")
        request = Thread.new { Firm.connection_pool.with_connection { attempt(payment(alice, "150")) } }
        Timeout.timeout(5) { sleep 0.01 until blocking_another_session? }
      end

      expect(request.value).to eq(:created)
      expect(payer.reload.balance_cents).to eq(0)
    end
  end
end
