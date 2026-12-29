# Super Admin dashboard to manage AI packages (limits, daily caps, models...) and the accounts using them.
class SuperAdmin::AiPackageCatalogController < SuperAdmin::ApplicationController
  before_action :set_package, only: %i[update destroy assign unassign sync move]

  def index
    @packages = AiTools::PackageCatalog.packages
    @groups = Ai::PackageSettings.groups
    @accounts = Account.order(:name, :id)
    @members = @packages.to_h { |package| [package.id, member_rows(package)] }
  end

  def publish
    hook = ENV.fetch('NETLIFY_BUILD_HOOK_URL', '').strip
    return redirect_to(super_admin_ai_package_catalog_index_path, alert: 'Set NETLIFY_BUILD_HOOK_URL to publish.') if hook.blank?

    response = Net::HTTP.post(URI(hook), '{}', 'Content-Type' => 'application/json')
    if response.is_a?(Net::HTTPSuccess)
      redirect_to super_admin_ai_package_catalog_index_path, notice: 'Website rebuild triggered. Packages and pricing will update shortly.'
    else
      redirect_to super_admin_ai_package_catalog_index_path, alert: "Publish failed (HTTP #{response.code})."
    end
  rescue StandardError => e
    redirect_to super_admin_ai_package_catalog_index_path, alert: "Publish failed: #{e.message}"
  end

  def create
    source = AiToolsAiPackage.find_by(id: params[:copy_from_package_id].to_i) if params[:copy_from_package_id].to_i.positive?
    settings = source ? source.values : Ai::PackageSettings.defaults
    package = AiToolsAiPackage.create!(name: params[:name].to_s.strip, slug: unique_slug(params[:name]),
                                       price: params.fetch(:price, 0).to_d, settings: settings,
                                       position: AiToolsAiPackage.maximum(:position).to_i + 1)
    redirect_to super_admin_ai_package_catalog_index_path(anchor: "package-#{package.id}"),
                notice: "#{package.name} created."
  rescue ActiveRecord::RecordInvalid => e
    redirect_to super_admin_ai_package_catalog_index_path, alert: e.record.errors.full_messages.to_sentence
  end

  def destroy
    if AiTools::PackageCatalog.accounts_for(@package).exists?
      redirect_to super_admin_ai_package_catalog_index_path,
                  alert: "#{@package.name} is still used by accounts. Remove those accounts first."
    else
      name = @package.name
      @package.destroy!
      redirect_to super_admin_ai_package_catalog_index_path, notice: "#{name} deleted."
    end
  end

  def update
    new_name = params[:name].presence || @package.name
    attrs = { name: new_name, settings: submitted_settings, price: params.fetch(:price, @package.price).to_d }
    attrs[:slug] = unique_slug(new_name, exclude_id: @package.id) if new_name != @package.name
    @package.update!(attrs)
    notice = "#{@package.name} saved."
    notice += " #{sync_notice(AiTools::PackageCatalog.sync!(@package))}" if params[:sync] == '1'
    redirect_to super_admin_ai_package_catalog_index_path(anchor: "package-#{@package.id}"), notice: notice
  rescue ActiveRecord::RecordInvalid => e
    redirect_to super_admin_ai_package_catalog_index_path, alert: e.record.errors.full_messages.to_sentence
  end

  def assign
    accounts = Account.where(id: Array(params[:account_ids]))
    results = accounts.to_h { |account| [account.id, AiTools::PackageCatalog.apply!(@package, account.id)] }
    redirect_to super_admin_ai_package_catalog_index_path(anchor: "package-#{@package.id}"),
                notice: "Applied #{@package.name} to #{accounts.size} account(s). #{sync_notice(results)}"
  end

  def unassign
    AiTools::PackageCatalog.unassign!(Account.find(params[:account_id]).id)
    redirect_to super_admin_ai_package_catalog_index_path(anchor: "package-#{@package.id}"), notice: 'Account removed from the package.'
  end

  def sync
    results = AiTools::PackageCatalog.sync!(@package)
    redirect_to super_admin_ai_package_catalog_index_path(anchor: "package-#{@package.id}"), notice: sync_notice(results, force: true)
  end

  def move
    packages = AiToolsAiPackage.ordered.to_a
    from = packages.index(@package)
    to = (from + (params[:direction] == 'up' ? -1 : 1)).clamp(0, packages.size - 1)
    packages.insert(to, packages.delete_at(from))
    # Renumber everything so packages sharing a position cannot block the move.
    AiToolsAiPackage.transaction do
      packages.each_with_index { |package, position| package.update!(position: position) }
    end
    redirect_to super_admin_ai_package_catalog_index_path, notice: 'Package order saved. Publish to website to update the pricing page.'
  end

  # Used by the AI Management list.
  def apply
    package = AiToolsAiPackage.find(params[:package_id])
    account = Account.find(params[:account_id])
    result = AiTools::PackageCatalog.apply!(package, account.id)
    redirect_to super_admin_ai_packages_path, notice: "#{package.name} applied to #{account.name}. #{sync_notice({ account.id => result })}"
  end

  private

  def set_package
    AiTools::PackageCatalog.packages
    @package = AiToolsAiPackage.find(params[:id])
  end

  def unique_slug(name, exclude_id: nil)
    base = name.to_s.parameterize.presence || 'package'
    slug = base
    suffix = 2
    while AiToolsAiPackage.where(slug: slug).where.not(id: exclude_id).exists?
      slug = "#{base}-#{suffix}"
      suffix += 1
    end
    slug
  end

  def submitted_settings
    submitted = params.fetch(:settings, {}).to_unsafe_h
    Ai::PackageSettings.fields.to_h do |key, field|
      raw = submitted.fetch(key, @package.values[key])
      raw = Ai::PackageSettings.from_display(field, raw) if submitted.key?(key)
      value = Ai::PackageSettings.cast(field, raw)
      value = field.default if field.options && field.options.exclude?(value)
      value = @package.values[key] if field.type == :secret && value.blank?
      [key, value]
    end
  end

  def member_rows(package)
    AiTools::PackageCatalog.accounts_for(package).map do |account|
      { account: account, diff: AiTools::PackageCatalog.diff(package, account.id) }
    end
  end

  def sync_notice(results, force: false)
    return 'No accounts use this package.' if force && results.empty?

    errors = results.values.flat_map(&:errors)
    parts = ["Synced #{results.size} account(s)."]
    reindex_notice = manual_reindex_notice(results)
    parts << reindex_notice if reindex_notice
    parts << "Errors: #{errors.first(3).join('; ')}" if errors.any?
    parts.join(' ')
  end

  def manual_reindex_notice(results)
    count = results.values.count(&:reindex_required)
    return if count.zero?

    "Manual RAG Re-index required for #{count} account(s) (RAG indexing settings changed)."
  end
end
