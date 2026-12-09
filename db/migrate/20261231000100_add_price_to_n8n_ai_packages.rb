class AddPriceToN8nAiPackages < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_ai_packages, :price, :decimal, precision: 10, scale: 2, default: 0, null: false
  end
end
