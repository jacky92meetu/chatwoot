class CreateAiToolsAiPackages < ActiveRecord::Migration[7.1]
  def change
    create_table :ai_tools_ai_packages do |t|
      t.string :name, null: false
      t.string :slug, null: false
      t.integer :position, null: false, default: 0
      t.jsonb :settings, null: false, default: {}
      t.timestamps
    end
    add_index :ai_tools_ai_packages, :slug, unique: true
  end
end
