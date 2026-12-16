# A super-admin managed AI package: a named set of per-account AI settings (limits, daily caps, models...).
# == Schema Information
#
# Table name: n8n_ai_packages
#
#  id         :bigint           not null, primary key
#  name       :string           not null
#  position   :integer          default(0), not null
#  price      :decimal(10, 2)   default(0.0), not null
#  settings   :jsonb            not null
#  slug       :string           not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#
# Indexes
#
#  index_n8n_ai_packages_on_slug  (slug) UNIQUE
#
class N8nAiPackage < ApplicationRecord
  self.table_name = 'n8n_ai_packages'

  DEFAULT_LIMITS = {
    'starter' => { 'spokes' => 3, 'spoke_imports' => 3, 'rag_sources' => 5, 'rag_pages' => 200, 'keyword_rules' => 100,
                   'ai_replies_month' => 1000 },
    'pro' => { 'spokes' => 10, 'spoke_imports' => 10, 'rag_sources' => 20, 'rag_pages' => 1000, 'keyword_rules' => 100,
               'ai_replies_month' => 5000 }
  }.freeze

  validates :name, presence: true, length: { maximum: 80 }
  validates :slug, presence: true, uniqueness: true

  scope :ordered, -> { order(:position, :id) }

  def self.ensure_defaults!
    DEFAULT_LIMITS.each_with_index do |(slug, limits), index|
      next if exists?(slug: slug)

      create!(slug: slug, name: slug.capitalize, position: index, settings: Ai::PackageSettings.defaults.merge(limits))
    end
  end

  # Package values with any missing field filled from the registry defaults.
  def values
    merged = Ai::PackageSettings.defaults.merge(settings.to_h)
    legacy_deep_model = merged.delete('model.gap.deep_model')
    merged['model.deep.model'] = legacy_deep_model if merged['model.deep.model'].to_s.blank? && legacy_deep_model.present?
    merged
  end
end
