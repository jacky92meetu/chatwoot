# Fetches the readable text of a web page so a draft URL can be tested before it is indexed.
# Uses SafeFetch (blocks private networks), a short timeout and a size cap.
module Ai
  class GapPageText
    class Error < StandardError; end

    MAX_BYTES = 1.megabyte
    MAX_CHARS = 6000

    def self.fetch(url)
      raise Error, 'The URL must start with http:// or https://.' unless url.to_s.match?(%r{\Ahttps?://}i)

      SafeFetch.fetch(url, max_bytes: MAX_BYTES, read_timeout: 10, allowed_content_type_prefixes: ['text/'],
                           allowed_content_types: ['application/xhtml+xml']) do |result|
        text(result.tempfile.read)
      end
    rescue SafeFetch::Error => e
      raise Error, "Could not read the page at this URL (#{e.message})."
    end

    def self.text(html)
      doc = Nokogiri::HTML(html.to_s.dup.force_encoding('UTF-8').scrub)
      doc.css('script, style, noscript, iframe, svg, form, nav, footer').remove
      content = doc.at_css('body')&.text.to_s.squish.first(MAX_CHARS)
      raise Error, 'The page has no readable text.' if content.blank?

      content
    end
  end
end
