module AiTools
  # Owns the token configuration of an imported OpenAPI/Swagger source. The token is
  # stored (encrypted when available) on the import itself and is only exposed to the
  # APIs created from that import. Templates reference it through a private placeholder.
  class SpokeImportAuth
    class Error < StandardError; end

    def initialize(import)
      @import = import
    end

    def save!(token: nil)
      @import.auth_type = 'none' if @import.auth_type.blank?
      prepare_placeholder_name if @import.auth_enabled?
      @import.auth_token = token.to_s.strip if @import.auth_enabled? && token.to_s.strip.present?
      @import.auth_token = nil unless @import.auth_enabled?

      raise ActiveRecord::RecordInvalid, @import unless @import.valid?
      raise Error, 'A token is required when authentication is enabled.' if @import.auth_enabled? && !@import.token_configured?

      @import.save!
      @import
    end

    private

    def prepare_placeholder_name
      return if @import.auth_global_var_name.present?

      base = "OPENAPI_#{@import.name.to_s.parameterize.tr('-', '_').upcase}_TOKEN"
      base = 'OPENAPI_IMPORT_TOKEN' if base == 'OPENAPI__TOKEN'
      @import.auth_global_var_name = base.first(100)
    end
  end
end
