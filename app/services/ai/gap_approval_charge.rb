# Charges the superadmin-configured gap approval credit price when an AI suggested fix is approved.
module Ai
  class GapApprovalCharge
    class Error < StandardError; end

    def self.charge!(query)
      amount = GapSettings.charge_credits(GapSettings.for(query.account_id))
      return 0 if amount.zero? || !AiTools::AiQuota.active?(query.account_id)

      result = AiTools::AiQuota.consume!(query.account_id, amount: amount, reason: 'knowledge_gap_fix')
      raise Error, "Not enough AI credits to approve this fix (#{amount} required)." unless result[:ok]

      query.update!(fix_credits_charged: query.fix_credits_charged + amount)
      ActionCharges.record_charge!(query.account_id, 'gap_approve', amount, result[:mode],
                                   { type: 'AiToolsAiUnansweredQuery', id: query.id },
                                   cycle_id: result[:cycle_id] || AiTools::BillingCycle.current_id(query.account_id))
      amount
    end
  end
end
