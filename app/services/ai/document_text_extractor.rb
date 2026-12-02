require 'open3'
require 'tempfile'
require 'nokogiri'

# Extracts plain text from local RAG uploads. Only text-bearing formats are
# supported; images are deliberately rejected. PDF extraction uses poppler's
# `pdftotext`; Office/ODT extraction reads the document XML from the archive.
module Ai
  class DocumentTextExtractor
    class Error < StandardError; end

    def self.extract(filename:, content_type:, bytes:)
      new(filename: filename, content_type: content_type, bytes: bytes).extract
    end

    def initialize(filename:, content_type:, bytes:)
      @filename = filename.to_s
      @content_type = content_type.to_s
      @bytes = bytes.to_s.b
    end

    def extract
      raise Error, 'The uploaded file is empty.' if @bytes.empty?

      extension = File.extname(@filename).downcase
      text = if N8nRagFile::TEXT_EXTENSIONS.include?(extension)
               decode_text
             else
               extract_document(extension)
             end
      normalize(text)
    end

    private

    def decode_text
      text = @bytes.dup.force_encoding('UTF-8')
      text = text.encode('UTF-8', invalid: :replace, undef: :replace, replace: '') unless text.valid_encoding?
      raise Error, 'The uploaded file does not look like text.' if text.include?("\u0000")

      text
    end

    def extract_document(extension)
      case extension
      when '.pdf' then pdf_text
      when '.doc' then doc_text
      when '.docx' then docx_text
      when '.pptx' then pptx_text
      when '.xlsx' then xlsx_text
      when '.odt' then odt_text
      else
        raise Error, 'Unsupported file type. Upload a PDF, DOC, DOCX, PPTX, XLSX, ODT, TXT, MD, CSV, JSON, XML, YAML, LOG or HTML file.'
      end
    end

    def pdf_text
      with_tempfile do |path|
        stdout, stderr, status = Open3.capture3('pdftotext', '-layout', path, '-')
        unless status.success?
          raise Error, "Could not extract PDF text#{": #{stderr.to_s.strip}" if stderr.present?}"
        end

        stdout
      end
    rescue Errno::ENOENT
      raise Error, 'PDF text extraction is not available on this server.'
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
      raise Error, "Extracted text is too large (maximum #{N8nRagFile::MAX_TEXT_BYTES / 1.megabyte} MB)." if value.bytesize > N8nRagFile::MAX_TEXT_BYTES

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
