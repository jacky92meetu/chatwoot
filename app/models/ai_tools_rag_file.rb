# Text document uploaded as a RAG source (local file upload). Images and other
# binary formats are intentionally rejected: the indexer only supports text.
# == Schema Information
#
# Table name: ai_tools_rag_files
#
#  id            :bigint           not null, primary key
#  byte_size     :integer          default(0), not null
#  content       :text             not null
#  content_type  :string
#  filename      :string           not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  account_id    :bigint           not null
#  hub_config_id :uuid             not null
#
# Indexes
#
#  index_ai_tools_rag_files_on_account_id     (account_id)
#  index_ai_tools_rag_files_on_hub_config_id  (hub_config_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (hub_config_id => ai_tools_rag_sources.id) ON DELETE => cascade
#
class AiToolsRagFile < ApplicationRecord
  self.table_name = 'ai_tools_rag_files'

  TEXT_EXTENSIONS = %w[.txt .md .markdown .csv .json .xml .yaml .yml .log .html .htm].freeze
  DOCUMENT_EXTENSIONS = %w[.pdf .doc .docx .pptx .xlsx .odt].freeze
  MEDIA_EXTENSIONS = %w[.mp3 .wav .m4a .aac .ogg .flac .mp4 .m4v .mov .webm .avi].freeze
  SUPPORTED_EXTENSIONS = (TEXT_EXTENSIONS + DOCUMENT_EXTENSIONS + MEDIA_EXTENSIONS).freeze

  belongs_to :hub_config, class_name: 'AiToolsRagSource', inverse_of: :rag_file
  belongs_to :account

  validates :filename, presence: true, length: { maximum: 255 }
  validates :content, presence: true
  validates :byte_size, numericality: { greater_than: 0 }
  validate :byte_size_within_limit
  validate :content_is_text

  def self.text_filename?(name)
    SUPPORTED_EXTENSIONS.include?(File.extname(name.to_s).downcase)
  end

  private

  def max_file_bytes
    Ai::RagUploadSettings.settings_for(account_id)['max_file_bytes']
  end

  def max_text_bytes
    Ai::RagUploadSettings.settings_for(account_id)['max_text_bytes']
  end

  def byte_size_within_limit
    return if byte_size.to_i <= max_file_bytes

    errors.add(:byte_size, "must be #{ActiveSupport::NumberHelper.number_to_human_size(max_file_bytes)} or smaller")
  end

  def content_is_text
    value = content.to_s
    if value.bytesize > max_text_bytes
      errors.add(:content, "must be #{ActiveSupport::NumberHelper.number_to_human_size(max_text_bytes)} or smaller")
    end
    errors.add(:content, 'must not contain binary data') if value.include?("\u0000")
    errors.add(:content, 'must be valid UTF-8 text') unless value.valid_encoding?
  end
end

