class Account::LifecycleService
  attr_reader :account, :previous_status, :current_status

  def initialize(account, previous_status:, current_status:)
    @account = account
    @previous_status = previous_status.to_s
    @current_status = current_status.to_s
  end

  def perform
    return unless account
    return if current_status.present? && account.status != current_status

    if account.suspended?
      suspend_account
    elsif account.active? && previous_status == 'suspended'
      resume_account
    end
  end

  private

  def suspend_account
    suspend_whatsapp
    Ai::ReplySession.clear_for_account!(account.id)
  end

  def resume_account
    resume_whatsapp
  end

  def suspend_whatsapp
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::EvolutionProvisioner.new(account).suspend_account
  rescue StandardError => e
    Rails.logger.warn("[AccountSuspension] WhatsApp suspend failed for account #{account.id}: #{e.class}: #{e.message}")
  end

  def resume_whatsapp
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::EvolutionProvisioner.new(account).resume_account
  rescue StandardError => e
    Rails.logger.warn("[AccountSuspension] WhatsApp resume failed for account #{account.id}: #{e.class}: #{e.message}")
  end
end
