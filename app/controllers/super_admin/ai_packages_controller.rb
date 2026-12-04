class SuperAdmin::AiPackagesController < SuperAdmin::ApplicationController
  def index
    @monitor = N8n::PackageMonitor.new
    @filters = { q: params[:q].to_s.strip, mode: params[:mode].to_s, alert: params[:alert].to_s }
    @summary = @monitor.summary
    @rows = filtered_rows(@monitor.rows)
    @orphan_instances = Whatsapp::OrphanInstanceCleanup.new.preview

    respond_to do |format|
      format.html
      format.json do
        render json: {
          summary: @summary,
          filters: @filters,
          accounts: @rows.map(&:as_json),
          orphan_instances: @orphan_instances
        }
      end
    end
  end

  def renew
    account = Account.find(params[:id])
    renewal = N8n::PackageRenewal.new(account, actor: current_super_admin).perform
    notice = if renewal.mode == N8n::AiQuota::MODE_CREDIT
               action = renewal.reason == 'reset_to_manual_target' ? 'set credits to' : 'added'
               "Renewed #{account.name}: #{action} #{renewal.top_up_amount} credits (balance #{renewal.credits_after})."
             else
               "Renewed #{account.name}: AI and RAG usage reset for the current cycle."
             end
    redirect_to super_admin_ai_packages_path, notice: notice
  rescue N8n::PackageRenewal::Error => e
    redirect_to super_admin_ai_packages_path, alert: e.message
  rescue StandardError => e
    Rails.logger.error("[SuperAdmin::AiPackagesController] renew failed: #{e.class}: #{e.message}")
    # rubocop:disable Rails/I18nLocaleTexts
    redirect_to super_admin_ai_packages_path, alert: 'Could not renew this package.'
    # rubocop:enable Rails/I18nLocaleTexts
  end

  def set_credits
    account = Account.find(params[:id])
    target = params[:target_balance].to_i
    balance = N8n::AiQuota.set_credits!(
      account.id, target: target, actor_id: current_super_admin.id,
                  note: "Set by superadmin #{current_super_admin.id}"
    )
    redirect_to super_admin_ai_packages_path,
                notice: "Set #{account.name} credits to #{balance}."
  rescue StandardError => e
    Rails.logger.error("[SuperAdmin::AiPackagesController] set credits failed: #{e.class}: #{e.message}")
    # rubocop:disable Rails/I18nLocaleTexts
    redirect_to super_admin_ai_packages_path, alert: 'Could not set credits for this account.'
    # rubocop:enable Rails/I18nLocaleTexts
  end

  def cleanup_whatsapp_instances
    cleanup = Whatsapp::OrphanInstanceCleanup.new
    preview = cleanup.preview
    removed = cleanup.purge!
    Rails.logger.info(
      "[SuperAdmin::AiPackagesController] orphan cleanup actor=#{current_super_admin.id} removed=#{removed.join(',')}"
    )
    notice = if removed.any?
               "Removed #{removed.length} orphan WhatsApp instance(s)."
             elsif preview.any?
               'Orphan instances were found, but none could be removed. Check the logs.'
             else
               'No orphan WhatsApp instances found.'
             end
    redirect_to super_admin_ai_packages_path, notice: notice
  end

  private

  def filtered_rows(rows)
    filter_by_alert(filter_by_mode(filter_by_name(rows)))
  end

  def filter_by_name(rows)
    return rows if @filters[:q].blank?

    rows.select { |row| row.account.name.to_s.downcase.include?(@filters[:q].downcase) }
  end

  def filter_by_mode(rows)
    return rows if @filters[:mode].blank?

    rows.select { |row| row.mode == @filters[:mode] }
  end

  def filter_by_alert(rows)
    return rows if @filters[:alert].blank?

    rows.select { |row| row.alert_codes.map(&:to_s).include?(@filters[:alert]) }
  end
end
