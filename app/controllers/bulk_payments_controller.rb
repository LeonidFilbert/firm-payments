class BulkPaymentsController < ApplicationController
  def create
    body = request.request_parameters
    result = CreateBulkPayment.call(payer_firm_uuid: body["payer_firm_uuid"], payments: body["payments"])

    render status: :created, json: {
      payment_ids: result.payment_ids,
      payer_balance: AmountFormatter.to_dollars(result.payer_balance_cents)
    }
  rescue CreateBulkPayment::Denied => e
    render status: :unprocessable_content, json: { error: e.message }
  end
end
