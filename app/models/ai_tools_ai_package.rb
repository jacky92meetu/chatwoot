# A super-admin managed AI package: a named set of per-account AI settings (limits, daily caps, models...).
# == Schema Information
#
# Table name: ai_tools_ai_packages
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
#  index_ai_tools_ai_packages_on_slug  (slug) UNIQUE
#
class AiToolsAiPackage < ApplicationRecord
  self.table_name = 'ai_tools_ai_packages'

  DEFAULT_LIMITS = {
    'growth' => { 'spokes' => 50, 'rag_sources' => 20, 'rag_pages' => 1000, 'keyword_rules' => 100,
                  'ai_replies_month' => 2000, 'account_agents_limit' => 5, 'account_inboxes_limit' => 2 },
    'pro' => { 'spokes' => 150, 'rag_sources' => 50, 'rag_pages' => 1500, 'keyword_rules' => 500,
               'ai_replies_month' => 5000, 'account_agents_limit' => 15, 'account_inboxes_limit' => 5 },
    'accuracy_plus' => { 'spokes' => 200, 'rag_sources' => 75, 'rag_pages' => 2000, 'keyword_rules' => 500,
                         'ai_replies_month' => 8000, 'account_agents_limit' => 25, 'account_inboxes_limit' => 10 }
  }.freeze

  DEFAULT_PRICES = { 'growth' => 29, 'pro' => 59, 'accuracy_plus' => 99 }.freeze

  ACCURACY_PLUS_MODELS = {
    'model.intent.model' => 'deepseek/deepseek-v4.1-flash-1017',
    'model.rerank.model' => Ai::SpokeRouting::DEFAULT_RERANK_MODEL,
    'model.chat.model' => 'anthropic/claude-haiku-5.5',
    'model.contextual.model' => Ai::ModelProviders::DEFAULT_CONTEXTUAL_MODEL,
    'model.embedding.model' => 'qwen/qwen3-embedding-8b',
    'model.embedding.dimensions' => 1024,
    'model.gap.model' => 'anthropic/claude-haiku-5.5',
    'model.deep.model' => 'openai/gpt-6-luna',
    'model.suggest.model' => 'anthropic/claude-haiku-5.5',
    'model.vision.model' => Ai::RagImageSettings::DEFAULT_MODEL,
    'model.media.model' => Ai::RagMediaSettings::DEFAULT_MODEL
  }.freeze

  validates :name, presence: true, length: { maximum: 80 }
  validates :slug, presence: true, uniqueness: true

  scope :ordered, -> { order(:position, :id) }

  def self.ensure_defaults!
    DEFAULT_LIMITS.each_with_index do |(slug, limits), index|
      next if exists?(slug: slug)

      settings = Ai::PackageSettings.defaults.merge(limits)
      settings.merge!(accuracy_plus_settings) if slug == 'accuracy_plus'
      create!(slug: slug, name: slug == 'accuracy_plus' ? 'Accuracy Plus' : slug.capitalize, position: index,
              price: DEFAULT_PRICES.fetch(slug, 0), settings: settings)
    end
  end

  def self.accuracy_plus_settings
    model_routings = Ai::ModelProviders::ROLES.to_h do |role|
      model = ACCURACY_PLUS_MODELS["model.#{role}.model"].to_s
      routing = role == 'embedding' || model.match?(%r{\A(?:qwen|deepseek)/}) ? 'floor' : 'flex'
      ["model.#{role}.routing", routing]
    end
    ACCURACY_PLUS_MODELS.merge(
      model_routings,
      'rag_rerank_enabled' => true,
      'rag_query_expansion_enabled' => true,
      'rag_contextual_retrieval_enabled' => true,
      'rag_fusion_mode' => 'rrf',
      'rag_chunk_strategy' => 'structured',
      'rag_answer_strictness' => 'cited'
    )
  end

  # Package values with any missing field filled from the registry defaults.
  def values
    merged = Ai::PackageSettings.defaults.merge(settings.to_h)
    legacy_deep_model = merged.delete('model.gap.deep_model')
    merged['model.deep.model'] = legacy_deep_model if merged['model.deep.model'].to_s.blank? && legacy_deep_model.present?
    merged
  end
end
