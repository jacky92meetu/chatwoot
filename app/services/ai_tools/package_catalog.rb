module AiTools
  # Applies AI packages to accounts and reports whether an account still matches its package.
  class PackageCatalog
    CUSTOMIZE = 'Customize'.freeze
    REINDEX_KEYS = %w[
      model.embedding.model model.embedding.dimensions model.embedding.provider model.embedding.base_url model.embedding.api_key
      model.contextual.model rag_contextual_retrieval_enabled rag_chunk_strategy rag_chunk_size rag_chunk_overlap
    ].freeze

    Result = Struct.new(:changed, :errors, :reindex_required, keyword_init: true)

    class << self
      def packages
        AiToolsAiPackage.ensure_defaults!
        AiToolsAiPackage.ordered.to_a
      end

      def package_id_for(account_id)
        AiTools::Limits.setting_values(account_id)['package_id'].to_i.positive? ? AiTools::Limits.setting_values(account_id)['package_id'].to_i : nil
      end

      def package_for(account_id)
        id = package_id_for(account_id)
        id && AiToolsAiPackage.find_by(id: id)
      end

      def account_ids_for(package)
        ids = AiToolsHubConfig.where(config_type: 'setting', name: AiTools::Limits::SETTING_NAME).pluck(:account_id)
        ids.select { |id| package_id_for(id) == package.id }
      end

      def accounts_for(package)
        Account.where(id: account_ids_for(package)).order(:id)
      end

      # [[field, package value, account value], ...] for every managed field that differs.
      def diff(package, account_id)
        values = package.values
        Ai::PackageSettings.fields.values.filter_map do |field|
          expected = values[field.key]
          actual = Ai::PackageSettings.read(account_id, field.key)
          [field, expected, actual] unless Ai::PackageSettings.match?(field, expected, actual)
        end
      end

      # Package name when the account is assigned and matches it, otherwise "Customize".
      def label_for(account_id)
        package = package_for(account_id)
        return CUSTOMIZE unless package

        diff(package, account_id).empty? ? package.name : CUSTOMIZE
      end

      def apply!(package, account_id)
        changed = []
        errors = []
        diff(package, account_id).each do |field, expected, _actual|
          write_field(account_id, field, expected)
          changed << field.key
        rescue StandardError => e
          errors << "#{field.label}: #{e.message}"
        end
        assign!(package, account_id)
        Result.new(changed: changed, errors: errors, reindex_required: changed.intersect?(REINDEX_KEYS))
      end

      def sync!(package)
        accounts_for(package).to_h { |account| [account.id, apply!(package, account.id)] }
      end

      def assign!(package, account_id)
        Ai::PackageSettings.assign_package(account_id, package.id)
      end

      def unassign!(account_id)
        Ai::PackageSettings.assign_package(account_id, 0)
      end

      private

      def write_field(account_id, field, expected)
        Ai::PackageSettings.write(account_id, field.key, expected)
      end
    end
  end
end
