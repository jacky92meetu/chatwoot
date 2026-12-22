class AddReasonToAiToolsAiPackageRenewals < ActiveRecord::Migration[7.0]
  def change
    add_column :ai_tools_ai_package_renewals, :reason, :string, null: false, default: 'renewal'
  end
end
