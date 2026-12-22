# == Schema Information
#
# Table name: ai_tools_ai_intent_rules
#
#  id          :bigint           not null, primary key
#  description :text
#  is_active   :boolean          default(TRUE), not null
#  keywords    :jsonb            not null
#  name        :string(100)      not null
#  reply       :text
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#  account_id  :bigint           not null
#
# Indexes
#
#  index_ai_tools_ai_intent_rules_on_account_and_name  (account_id,name) UNIQUE
#  index_ai_tools_ai_intent_rules_on_account_id        (account_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
# Keyword-routing intent. A whole-word keyword hit selects the intent before the LLM classifier runs.
class AiToolsAiIntentRule < ApplicationRecord
  MAX_KEYWORDS = 500
  MAX_KEYWORD_LENGTH = 100
  MAX_REPLY_LENGTH = 2000

  belongs_to :account

  before_validation :normalize_keywords
  # Cached RAG answers may have been produced under the old rule.
  after_commit -> { Ai::QaCache.clear!(account_id) }

  validates :name, presence: true, length: { maximum: 100 },
                   format: { with: /\A[a-z_]+\z/, message: 'may only contain lowercase letters and underscores' },
                   uniqueness: { scope: :account_id }
  validates :reply, length: { maximum: MAX_REPLY_LENGTH }
  validates :is_active, inclusion: { in: [true, false] }
  validate :keywords_are_valid
  validate :name_not_used_by_hub_intent

  # Shape consumed by Ai::HubRouter (same keys as an `intent` hub config row).
  # A rule with a reply answers directly with that text; without one it only labels the message.
  def to_router_intent
    intent = { 'name' => name, 'type' => 'intent', 'description' => description.to_s, 'keywords' => keywords }
    intent.merge!('direct' => true, 'directReply' => reply) if reply.present?
    intent
  end

  private

  def normalize_keywords
    self.reply = reply.to_s.strip.presence
    self.keywords = Array(keywords).map { |keyword| keyword.to_s.strip.downcase }.compact_blank.uniq
  end

  def keywords_are_valid
    errors.add(:keywords, "must have at most #{MAX_KEYWORDS} entries") if keywords.size > MAX_KEYWORDS
    return if keywords.all? { |keyword| keyword.length <= MAX_KEYWORD_LENGTH }

    errors.add(:keywords, "must each be #{MAX_KEYWORD_LENGTH} characters or fewer")
  end

  def name_not_used_by_hub_intent
    return if account_id.blank? || name.blank?
    return unless AiToolsHubConfig.exists?(account_id: account_id, config_type: 'intent', name: name)

    errors.add(:name, 'is already used by a built-in intent')
  end
end
