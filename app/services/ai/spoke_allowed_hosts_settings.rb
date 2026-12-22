# Superadmin editor for the spoke host allowlist (`spokeAllowedHosts` hub setting).
module Ai
  class SpokeAllowedHostsSettings
    NAME = AiTools::SpokeUrlGuard::ALLOWED_HOSTS_SETTING
    HOST_FORMAT = /\A[a-z0-9][a-z0-9._-]*\z/

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        { hosts: hosts_for(account_id) }
      end

      def hosts_for(account_id)
        value = HubSettingStore.effective_value(account_id, NAME, default: [])
        hosts = case value
                when Array then value
                when String then value.split(',')
                else []
                end
        hosts.map { |host| host.to_s.strip.downcase }.compact_blank.uniq
      end

      def update!(account_id, hosts)
        list = Array(hosts).map { |host| host.to_s.strip.downcase }.compact_blank.uniq
        invalid = list.reject { |host| HOST_FORMAT.match?(host) }
        raise InvalidError, "Invalid allowed host: #{invalid.first}" if invalid.any?

        HubSettingStore.write_value!(account_id, NAME, list,
                                     description: 'Trusted hostnames allowed by API spokes. Allowlisted hosts bypass the private-network SSRF check.')
        payload(account_id)
      end
    end
  end
end