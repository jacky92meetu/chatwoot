# Text document uploaded as a RAG source (local file upload). Images and other
# binary formats are intentionally rejected: the indexer only supports text.
class N8nRagFile < ApplicationRecord
  self.table_name = 'n8n_rag_files'

  MAX_BYTES = 10.megabytes
  MAX_TEXT_BYTES = 2.megabytes
  TEXT_EXTENSIONS = %w[.txt .md .markdown .csv .json .xml .yaml .yml .log .html .htm].freeze
  DOCUMENT_EXTENSIONS = %w[.pdf .doc .docx .pptx .xlsx .odt].freeze
  SUPPORTED_EXTENSIONS = (TEXT_EXTENSIONS + DOCUMENT_EXTENSIONS).freeze

  belongs_to :hub_config, class_name: 'N8nHubConfig', inverse_of: :rag_file
  belongs_to :account

  validates :filename, presence: true, length: { maximum: 255 }
  validates :content, presence: true
  validates :byte_size, numericality: { greater_than: 0, less_than_or_equal_to: MAX_BYTES }
  validate :content_is_text

  def self.text_filename?(name)
    SUPPORTED_EXTENSIONS.include?(File.extname(name.to_s).downcase)
  end

  private

  def content_is_text
    value = content.to_s
    errors.add(:content, "must be #{MAX_TEXT_BYTES / 1.megabyte} MB or smaller") if value.bytesize > MAX_TEXT_BYTES
    errors.add(:content, 'must not contain binary data') if value.include?("\u0000")
    errors.add(:content, 'must be valid UTF-8 text') unless value.valid_encoding?
  end
end

