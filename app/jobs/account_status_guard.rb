module AccountStatusGuard
  private

  def account_active?(account_or_id)
    account = account_or_id.is_a?(Account) ? account_or_id : Account.find_by(id: account_or_id)
    account.nil? || account.active?
  end

  def skip_if_account_suspended(account_or_id, label: self.class.name)
    account = account_or_id.is_a?(Account) ? account_or_id : Account.find_by(id: account_or_id)
    return false unless account&.suspended?

    Rails.logger.info("[AccountSuspension] skipped #{label} account_id=#{account.id}")
    true
  end

  def skip_if_ai_disabled(account_or_id, label: self.class.name)
    account = account_or_id.is_a?(Account) ? account_or_id : Account.find_by(id: account_or_id)
    return false unless account && Ai::Availability.disabled?(account.id)

    Rails.logger.info("[Ai::Availability] skipped #{label} account_id=#{account.id}")
    true
  end
end
