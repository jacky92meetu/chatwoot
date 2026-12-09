class CreateN8nAiCostScenarios < ActiveRecord::Migration[7.1]
  def change
    create_table :n8n_ai_cost_scenarios do |t|
      t.string :name, null: false
      t.jsonb :inputs, null: false, default: {}
      t.jsonb :result, null: false, default: {}
      t.bigint :created_by_id
      t.timestamps
    end
  end
end
