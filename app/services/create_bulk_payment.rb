# Pays many firms from one firm's balance, all or nothing. Raises Denied, with
# nothing written, when the request can't be honoured.
class CreateBulkPayment
  class Denied < StandardError; end

  Result = Data.define(:payment_ids, :payer_balance_cents)
  Line = Data.define(:payee_uuid, :amount_cents, :description)

  # Caps how long one request can hold its row locks.
  MAX_PAYMENTS = 1000
  UUID_FORMAT = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

  def self.call(...) = new(...).call

  def initialize(payer_firm_uuid:, payments:)
    @payer_uuid = payer_firm_uuid
    @payments = payments
  end

  def call
    lines = validated_lines

    Firm.transaction do
      ids = lock_firms([ @payer_uuid, *lines.map(&:payee_uuid) ].uniq)
      payer_balance_cents = move_money(ids, lines)
      Result.new(payment_ids: insert_payments(ids, lines), payer_balance_cents:)
    end
  end

  private

  # Everything here runs before the first database call.
  def validated_lines
    deny!("payer_firm_uuid must be a uuid") unless uuid?(@payer_uuid)
    @payer_uuid = @payer_uuid.downcase # uuids are case insensitive, the text column isn't
    deny!("payments must be a non-empty list") if !@payments.is_a?(Array) || @payments.empty?
    deny!("payments must have at most #{MAX_PAYMENTS} entries") if @payments.size > MAX_PAYMENTS

    @payments.each_with_index.map { |payment, index| validated_line(payment, "payments[#{index}]") }
  end

  def validated_line(payment, at)
    deny!("#{at} must be an object") unless payment.is_a?(Hash)
    payee_uuid, amount, description = payment.values_at("payee_firm_uuid", "amount", "description")

    deny!("#{at}.payee_firm_uuid must be a uuid") unless uuid?(payee_uuid)
    payee_uuid = payee_uuid.downcase
    deny!("#{at}.payee_firm_uuid is the payer, a firm can't pay itself") if payee_uuid == @payer_uuid
    deny!("#{at}.description must be text") unless storable_text?(description)

    Line.new(payee_uuid:, amount_cents: AmountParser.to_cents(amount), description:)
  rescue AmountParser::InvalidAmount => e
    deny!("#{at}.amount #{e.message}")
  end

  # Takes every lock up front and in id order, so requests that share firms queue
  # instead of deadlocking. This has to be its own statement: the update locks in
  # whatever order its plan visits rows, and it needs a snapshot taken after the wait.
  def lock_firms(uuids)
    ids = Firm.where(uuid: uuids).order(:id).lock("FOR NO KEY UPDATE").pluck(:uuid, :id).to_h
    unknown = uuids - ids.keys
    deny!("unknown firm: #{unknown.join(', ')}") if unknown.any?
    ids
  end

  # Returns the payer's new balance. One row per firm: UPDATE ... FROM applies only
  # one matching row, so a payee listed twice would lose a credit.
  def move_money(ids, lines)
    payer_id = ids.fetch(@payer_uuid)
    deltas = lines.group_by { |line| ids.fetch(line.payee_uuid) }
                  .transform_values { |payee_lines| payee_lines.sum(&:amount_cents) }
    deltas[payer_id] = -lines.sum(&:amount_cents)

    # The update skips rows it can't apply, so only this transaction undoes a partial
    # move: any missing firm has to raise. The lock step already proved they all exist,
    # which leaves one reason each. The payer goes first, so its reason wins.
    balances = apply_deltas(deltas)
    deny!("insufficient funds") unless balances.key?(payer_id)
    over_maximum = ids.select { |_uuid, id| !balances.key?(id) }.keys
    deny!("payee balance would exceed the maximum: #{over_maximum.join(', ')}") if over_maximum.any?

    balances.fetch(payer_id)
  end

  # Returns new balances by firm id. A row updates only when its new balance fits the
  # column; bigint keeps the addition itself from overflowing before the check runs.
  def apply_deltas(deltas)
    placeholders = Array.new(deltas.size, "(?, ?)").join(", ")
    sql = Firm.sanitize_sql_array([ <<~SQL, *deltas.to_a.flatten, AmountParser::MAX_CENTS ])
      UPDATE firms
      SET balance_cents = firms.balance_cents + deltas.cents
      FROM (VALUES #{placeholders}) AS deltas (firm_id, cents)
      WHERE firms.id = deltas.firm_id AND firms.balance_cents::bigint + deltas.cents BETWEEN 0 AND ?
      RETURNING firms.id, firms.balance_cents
    SQL
    Firm.connection.select_rows(sql, "Move money").to_h
  end

  def insert_payments(ids, lines)
    rows = lines.map do |line|
      {
        payer_firm_id: ids.fetch(@payer_uuid),
        payee_firm_id: ids.fetch(line.payee_uuid),
        amount_cents: line.amount_cents,
        description: line.description
      }
    end
    Payment.insert_all!(rows, returning: :id).rows.flatten
  end

  def uuid?(value) = value.is_a?(String) && value.valid_encoding? && value.match?(UUID_FORMAT)

  # Postgres text can't hold NUL bytes.
  def storable_text?(value) = value.is_a?(String) && value.valid_encoding? && value.exclude?("\0")

  def deny!(message) = raise(Denied, message)
end
