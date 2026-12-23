require 'base64'
require 'open3'
require 'tempfile'
require 'tmpdir'

# OCR fallback for scanned/image-only PDFs. The normal extractor uses pdftotext;
# when a PDF has no text layer, pages are rendered with pdftoppm and read by the
# account's configured vision model.
module Ai
  class PdfOcr
    BATCH_SIZE = 6
    MAX_PAGES = 40
    DPI = 100
    MAX_OUTPUT_TOKENS = 6_000

    PROMPT = <<~PROMPT.freeze
      Read all visible text from these PDF page images in order.
      Return only the text that appears on the pages, preserving headings, lists,
      tables and labels as plain text. For every page, start with an exact marker
      of the form [[PAGE:<absolute PDF page number>]]. Do not renumber pages.
      Do not describe the images or add commentary. If a page has no readable
      text, still include its [[PAGE:<number>]] marker with no body.
    PROMPT

    class Error < StandardError; end

    class << self
      def extract(bytes:, filename:, account_id:, max_text_bytes:)
        new(bytes: bytes, filename: filename, account_id: account_id, max_text_bytes: max_text_bytes).extract
      end

      def extract_pages(bytes:, filename:, account_id:, max_text_bytes:, on_progress: nil)
        new(bytes: bytes, filename: filename, account_id: account_id, max_text_bytes: max_text_bytes,
            on_progress: on_progress).extract_pages
      end

      def enabled?(account_id)
        settings = Ai::RagImageSettings.settings_for(account_id)
        settings['enabled'] == true && settings['mode'].to_s.in?(%w[vision auto])
      end
    end

    def initialize(bytes:, filename:, account_id:, max_text_bytes:, on_progress: nil)
      @bytes = bytes.to_s.b
      @filename = filename.to_s
      @account_id = account_id
      @max_text_bytes = max_text_bytes.to_i
      @on_progress = on_progress
    end

    def extract
      pages = extract_pages
      return nil if pages.nil?

      text = pages.map { |page| "[[PAGE:#{page[:number]}]]\n#{page[:text]}" }.join("\n\n").strip
      return nil if text.blank?

      raise Error, "Scanned PDF text is too large (maximum #{ActiveSupport::NumberHelper.number_to_human_size(@max_text_bytes)})." \
        if text.bytesize > @max_text_bytes

      text
    rescue Error
      raise
    rescue StandardError => e
      raise Error, "Could not OCR scanned PDF: #{e.message}"
    end

    def extract_pages
      return nil unless self.class.enabled?(@account_id)

      cfg = Ai::HubConfig.load(@account_id)
      result = []
      with_source do |source|
        Dir.mktmpdir('rag-pdf-ocr') do |dir|
          pages = render_pages(source, dir)
          result.concat(ocr_pages(cfg, pages)) if pages.any?
        end
      end
      result
    rescue Error
      raise
    rescue StandardError => e
      raise Error, "Could not OCR scanned PDF: #{e.message}"
    end

    private

    # OCR runs in small batches to keep each vision request inside provider
    # limits and to keep the upload progress moving.
    def ocr_pages(cfg, pages)
      total = pages.length
      result = []
      report_progress(0, total)
      pages.each_slice(BATCH_SIZE) do |batch|
        expected = batch.map { |entry| entry[:page] }
        parsed = parse_pages(ocr_batch(cfg, batch, expected), expected)
        expected.select { |page_number| parsed[page_number].blank? }.each do |page_number|
          entry = batch.find { |item| item[:page] == page_number }
          parsed[page_number] = single_page_text(cfg, entry, page_number)
        end
        result.concat(page_results(expected, parsed))
        report_progress(result.length, total)
      end
      result
    end

    def page_results(expected, parsed)
      expected.map { |page_number| { number: page_number, text: parsed[page_number].to_s.strip } }
    end

    def report_progress(done, total)
      @on_progress&.call(done, total, 'ocr')
    end

    def render_pages(source, dir)
      prefix = File.join(dir, 'page')
      _stdout, stderr, status = Open3.capture3(
        'pdftoppm', '-f', '1', '-l', MAX_PAGES.to_s, '-r', DPI.to_s, '-png', source, prefix
      )
      unless status.success?
        detail = stderr.to_s.strip
        raise Error, "Could not render the scanned PDF pages: #{detail}" if detail.present?

        raise Error, 'Could not render the scanned PDF pages.'
      end

      paths = Dir[File.join(dir, 'page-*.png')].sort_by { |path| path[/-(\d+)\.png\z/, 1].to_i }
      paths.map { |path| { path: path, page: path[/-(\d+)\.png\z/, 1].to_i } }
    rescue Errno::ENOENT
      raise Error, 'Scanned PDF OCR is not available on this server.'
    end

    def ocr_batch(cfg, pages, expected)
      AiTools::RagReindexQuota.ensure_available!(
        @account_id, message: 'Not enough AI credits to OCR this PDF. Please top up AI credits and try again.'
      )
      settings = Ai::RagImageSettings.settings_for(@account_id)
      images = pages.filter_map { |entry| image_content(entry[:path], settings) }
      raise Error, 'The rendered PDF pages exceed the configured image size limit.' if images.empty?

      prompt = "#{PROMPT}\nPages in this request: #{expected.join(', ')}"
      data = Ai::LlmClients.for(cfg, 'vision', account_id: @account_id).chat(
        model: Ai::RagImageSettings.model_for(@account_id),
        max_tokens: MAX_OUTPUT_TOKENS,
        temperature: 0,
        messages: [{ role: 'user', content: [{ type: 'text', text: prompt }] + images }]
      )
      data.dig('choices', 0, 'message', 'content').to_s.strip
    end

    def single_page_text(cfg, entry, page_number)
      return '' unless entry

      AiTools::RagReindexQuota.ensure_available!(
        @account_id, message: 'Not enough AI credits to OCR this PDF. Please top up AI credits and try again.'
      )
      settings = Ai::RagImageSettings.settings_for(@account_id)
      image = image_content(entry[:path], settings)
      return '' unless image

      prompt = "#{PROMPT}\nThis request contains only absolute PDF page #{page_number}. Return its [[PAGE:#{page_number}]] marker and text."
      data = Ai::LlmClients.for(cfg, 'vision', account_id: @account_id).chat(
        model: Ai::RagImageSettings.model_for(@account_id),
        max_tokens: 2_000,
        temperature: 0,
        messages: [{ role: 'user', content: [{ type: 'text', text: prompt }, image] }]
      )
      raw = data.dig('choices', 0, 'message', 'content').to_s
      parsed = parse_pages(raw, [page_number])[page_number].to_s.strip
      parsed.presence || raw.gsub(/\[\[PAGE:\d+\]\]/, '').strip
    end

    def parse_pages(text, expected)
      parsed = text.to_s.scan(/\[\[PAGE:(\d+)\]\]\s*(.*?)(?=\[\[PAGE:\d+\]\]|\z)/m).to_h do |number, body|
        [number.to_i, body.to_s.strip]
      end
      # A model occasionally labels a single-page retry as PAGE 1. Keep only
      # expected absolute page numbers so batch labels cannot corrupt the index.
      expected.each_with_object({}) do |number, out|
        out[number] = parsed[number] if parsed.key?(number)
      end
    end

    def image_content(path, settings)
      bytes = File.binread(path)
      return nil if bytes.bytesize > settings['max_image_bytes'].to_i

      { type: 'image_url', image_url: { url: "data:image/png;base64,#{Base64.strict_encode64(bytes)}" } }
    end

    def with_source
      file = Tempfile.new(['rag-pdf-ocr', File.extname(@filename)])
      file.binmode
      file.write(@bytes)
      file.flush
      yield file.path
    ensure
      file&.close!
    end
  end
end
