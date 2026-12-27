class BulkPaymentsController < ApplicationController
  # Reads the raw body because Rails drops null entries from the arrays in its own
  # parsed copy, which would pay part of a request.
  def create
    body = JSON.parse(request.raw_post)
    raise CreateBulkPayment::Denied, "body must be a JSON object" unless body.is_a?(Hash)

    result = CreateBulkPayment.call(payer_firm_uuid: body["payer_firm_uuid"], payments: body["payments"])
    render status: :created, json: {
      payment_ids: result.payment_ids,
      payer_balance: AmountFormatter.to_dollars(result.payer_balance_cents)
    }
  rescue JSON::ParserError
    head :bad_request
  rescue CreateBulkPayment::Denied => e
    render status: :unprocessable_content, json: { error: e.message }
  end
end
