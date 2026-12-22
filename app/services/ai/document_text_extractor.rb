require 'open3'
require 'tempfile'
require 'nokogiri'

# Extracts plain text from local RAG uploads. Only text-bearing formats are
# supported; images are deliberately rejected. PDF extraction uses poppler's
# `pdftotext`, with a vision OCR fallback for scanned/image-only PDFs; Office/ODT
# extraction reads the document XML from the archive.
module Ai
  class DocumentTextExtractor
    class Error < StandardError; end

    def self.extract(filename:, content_type:, bytes:, max_text_bytes: nil, account_id: nil)
      new(filename: filename, content_type: content_type, bytes: bytes, max_text_bytes: max_text_bytes,
          account_id: account_id).extract
    end

    def self.extract_pages(filename:, content_type:, bytes:, max_text_bytes: nil, account_id: nil, on_progress: nil)
      new(filename: filename, content_type: content_type, bytes: bytes, max_text_bytes: max_text_bytes,
          account_id: account_id, on_progress: on_progress).extract_pages
    end

    def initialize(filename:, content_type:, bytes:, max_text_bytes: nil, account_id: nil, on_progress: nil)
      @filename = filename.to_s
      @content_type = content_type.to_s
      @bytes = bytes.to_s.b
      @max_text_bytes = max_text_bytes || Ai::RagUploadSettings::DEFAULTS['max_text_bytes']
      @account_id = account_id
      @on_progress = on_progress
    end

    def extract
      pages = extract_pages
      text = if File.extname(@filename).downcase == '.pdf'
               pages.map { |page| "[[PAGE:#{page[:number]}]]\n#{page[:text]}" }.join("\n\n")
             else
               pages.map { |page| page[:text] }.join("\n\n")
             end
      normalize(text)
    end

    def extract_pages
      raise Error, 'The uploaded file is empty.' if @bytes.empty?

      report_progress(0, 1)
      extension = File.extname(@filename).downcase
      pages = if AiToolsRagFile::TEXT_EXTENSIONS.include?(extension)
                [{ number: 1, text: normalize_page(decode_text) }]
              elsif AiToolsRagFile::MEDIA_EXTENSIONS.include?(extension)
                [{ number: 1, text: normalize_page(media_text(extension)) }]
              elsif extension == '.pdf'
                pdf_pages
              else
                [{ number: 1, text: normalize_page(extract_document(extension)) }]
              end
      total_bytes = pages.sum { |page| page[:text].to_s.bytesize }
      if total_bytes > @max_text_bytes
        raise Error, "Extracted text is too large (maximum #{ActiveSupport::NumberHelper.number_to_human_size(@max_text_bytes)})."
      end

      report_progress([pages.length, 1].max, [pages.length, 1].max)
      pages
    end

    private

    def report_progress(done, total)
      @on_progress&.call(done, total, 'extract')
    end

    def ocr_pages
      options = { bytes: @bytes, filename: @filename, account_id: @account_id, max_text_bytes: @max_text_bytes }
      options[:on_progress] = @on_progress if @on_progress
      Ai::PdfOcr.extract_pages(**options)
    end

    def decode_text
      text = @bytes.dup.force_encoding('UTF-8')
      text = text.encode('UTF-8', invalid: :replace, undef: :replace, replace: '') unless text.valid_encoding?
      raise Error, 'The uploaded file does not look like text.' if text.include?("\u0000")

      text
    end

    def media_text(extension)
      raise Error, 'Media extraction needs an account context.' if @account_id.blank?

      kind = AiToolsRagFile::MEDIA_EXTENSIONS.include?(extension) &&
             %w[.mp3 .wav .m4a .aac .ogg .flac].include?(extension) ? 'audio' : 'video'
      settings = Ai::RagMediaSettings.settings_for(@account_id)
      unless settings["#{kind}_enabled"] == true
        raise Error, "#{kind.capitalize} understanding is disabled for this account."
      end

      cfg = Ai::HubConfig.load(@account_id)
      text = Ai::RagMediaReader.new(cfg: cfg, account_id: @account_id, settings: settings)
                               .describe_bytes(bytes: @bytes, content_type: @content_type,
                                               filename: @filename, kind: kind)
      raise Error, 'No readable speech or media description was found in this file.' if text.blank?

      text
    rescue Ai::RagMediaSettings::InvalidError => e
      raise Error, e.message
    end

    def extract_document(extension)
      case extension
      when '.doc' then doc_text
      when '.docx' then docx_text
      when '.pptx' then pptx_text
      when '.xlsx' then xlsx_text
      when '.odt' then odt_text
      else
        raise Error, 'Unsupported file type. Upload a PDF, DOC, DOCX, PPTX, XLSX, ODT, TXT, MD, CSV, JSON, XML, YAML, LOG or HTML file.'
      end
    end

    def pdf_pages
      page_count = pdf_page_count
      with_tempfile do |path|
        stdout, stderr, status = Open3.capture3('pdftotext', '-layout', path, '-')
        unless status.success?
          raise Error, "Could not extract PDF text: #{stderr.to_s.strip}"
        end

        text_pages = stdout.to_s.split("\f", -1).map { |page| normalize_page(page) }
        text_pages = [normalize_page(stdout)] if text_pages.length <= 1 && page_count.to_i > 1
        if page_count.to_i.positive? && text_pages.length != page_count
          text_pages = Array.new(page_count) { |index| normalize_page(page_text(path, index + 1)) }
        end
        text_pages = text_pages.first(page_count) if page_count.to_i.positive?
        text_pages = Array.new(page_count, '') if page_count.to_i.positive? && text_pages.empty?

        if text_pages.all?(&:blank?)
          pages = ocr_pages
          return pages if pages.present?

          raise Error, 'This PDF contains no readable text. It looks like a scanned/image-only PDF; ' \
                       'enable RAG image understanding or upload a text-based PDF.'
        end

        if text_pages.any?(&:blank?) && Ai::PdfOcr.enabled?(@account_id)
          ocr_fallback = ocr_pages || []
          ocr_fallback.each do |page|
            index = page[:number].to_i - 1
            text_pages[index] = page[:text] if index >= 0 && text_pages[index].blank? && page[:text].present?
          end
        end

        text_pages.each_with_index.map { |text, index| { number: index + 1, text: text } }
      end
    rescue Ai::PdfOcr::Error => e
      raise Error, e.message
    rescue Errno::ENOENT
      raise Error, 'PDF text extraction is not available on this server.'
    end

    def page_text(path, page)
      stdout, _stderr, = Open3.capture3('pdftotext', '-layout', '-f', page.to_s, '-l', page.to_s, path, '-')
      stdout
    end

    def pdf_page_count
      with_tempfile do |path|
        stdout, _stderr, status = Open3.capture3('pdfinfo', path)
        return nil unless status.success?

        stdout[/^Pages:\s+(\d+)/i, 1].to_i
      end
    rescue Errno::ENOENT
      nil
    end

    def normalize_page(text)
      text.to_s.gsub("\r\n", "\n").gsub("\r", "\n").gsub(/\n{3,}/, "\n\n").strip
    end

    def doc_text
      with_tempfile do |path|
        stdout, stderr, status = Open3.capture3('antiword', path)
        unless status.success?
          raise Error, "Could not extract DOC text#{": #{stderr.to_s.strip}" if stderr.present?}"
        end

        stdout
      end
    rescue Errno::ENOENT
      raise Error, 'Legacy DOC text extraction is not available on this server.'
    end

    def docx_text
      with_tempfile do |path|
        doc = parse_xml(zip_entry(path, 'word/document.xml'))
        return '' unless doc

        paragraphs = doc.xpath('//p').map { |paragraph| paragraph.xpath('.//t').map(&:text).join }
        paragraphs = doc.xpath('//t').map(&:text) if paragraphs.empty?
        paragraphs.join("\n")
      end
    end

    def pptx_text
      with_tempfile do |path|
        entries = zip_entries(path).select { |entry| entry.match?(%r{\Appt/slides/slide\d+\.xml\z}) }
        entries.sort_by { |entry| entry[/slide(\d+)/, 1].to_i }.map do |entry|
          doc = parse_xml(zip_entry(path, entry))
          doc ? doc.xpath('//t').map(&:text).join(' ') : ''
        end.reject(&:blank?).join("\n\n")
      end
    end

    def xlsx_text
      with_tempfile do |path|
        shared_doc = parse_xml(zip_entry(path, 'xl/sharedStrings.xml'))
        shared = shared_doc ? shared_doc.xpath('//si').map { |node| node.xpath('.//t').map(&:text).join } : []
        sheets = zip_entries(path).select { |entry| entry.match?(%r{\Axl/worksheets/sheet\d+\.xml\z}) }
        lines = []

        sheets.each do |entry|
          doc = parse_xml(zip_entry(path, entry))
          next unless doc

          doc.xpath('//row').each do |row|
            cells = row.xpath('./c').map do |cell|
              if cell['t'] == 's'
                shared[cell.text.to_i].to_s
              else
                cell.xpath('.//t').map(&:text).join.presence || cell.xpath('.//v').map(&:text).join
              end
            end
            line = cells.reject(&:blank?).join(' | ')
            lines << line if line.present?
          end
        end
        lines = shared.dup if lines.empty? && shared.any?
        lines.join("\n")
      end
    end

    def odt_text
      with_tempfile do |path|
        doc = parse_xml(zip_entry(path, 'content.xml'))
        return '' unless doc

        doc.xpath('//p | //h').map(&:text).join("\n")
      end
    end

    def normalize(text)
      value = text.to_s.gsub("\r\n", "\n").gsub("\r", "\n").gsub("\f", "\n\n").gsub(/\n{3,}/, "\n\n").strip
      raise Error, 'No readable text was found in this file.' if value.empty?
      if value.bytesize > @max_text_bytes
        raise Error, "Extracted text is too large (maximum #{ActiveSupport::NumberHelper.number_to_human_size(@max_text_bytes)})."
      end

      value
    end

    def with_tempfile
      file = Tempfile.new(['rag-upload', File.extname(@filename)])
      file.binmode
      file.write(@bytes)
      file.flush
      yield file.path
    ensure
      file&.close!
    end

    def zip_entries(path)
      stdout, _stderr, status = Open3.capture3('unzip', '-Z1', path)
      status.success? ? stdout.lines.map(&:strip).reject(&:empty?) : []
    rescue Errno::ENOENT
      raise Error, 'ZIP extraction is not available on this server.'
    end

    def zip_entry(path, name)
      stdout, _stderr, status = Open3.capture3('unzip', '-p', path, name)
      status.success? ? stdout : ''
    rescue Errno::ENOENT
      raise Error, 'ZIP extraction is not available on this server.'
    end

    def parse_xml(xml)
      return nil if xml.blank?

      doc = Nokogiri::XML(xml)
      return nil unless doc.root

      doc.remove_namespaces!
      doc
    rescue Nokogiri::XML::SyntaxError
      nil
    end
  end
end
