class AddReasonToN8nAiPackageRenewals < ActiveRecord::Migration[7.0]
  def change
    add_column :n8n_ai_package_renewals, :reason, :string, null: false, default: 'renewal'
  end
end
