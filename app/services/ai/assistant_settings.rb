# Per-account AI assistant identity and global instructions, shared by the
# account settings page and the Hub Router.
module Ai
  class AssistantSettings
    SHOW_NAME_SETTING = 'aiBotEnabled'.freeze
    PROMPT_SETTING = 'global_system_prompt'.freeze
    RAG_RULES_SETTING = 'rag_answer_rules'.freeze
    DEFAULT_PROMPT = 'You are the customer support AI assistant replying on WhatsApp. Reply in the same language the customer used. Be short, friendly and helpful, and never invent prices, dates, links or contact details.'.freeze
    DEFAULT_RAG_RULES = 'Answer ONLY with information found in the CONTEXT below, which comes from our knowledge base. ' \
                        'Do NOT use general knowledge, do NOT guess. If the CONTEXT does not contain the answer, reply with exactly: NO_ANSWER. ' \
                        'Do not expand, define, or guess the meaning of an acronym or abbreviation unless the expansion ' \
                        'appears verbatim in CONTEXT.'.freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        { show_name: show_name(account_id), global_system_prompt: global_system_prompt(account_id),
          rag_answer_rules: rag_answer_rules(account_id), default_prompt: DEFAULT_PROMPT,
          default_rag_answer_rules: DEFAULT_RAG_RULES }
      end

      def show_name(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: SHOW_NAME_SETTING)
        value = row && (row.value.presence || row.default_value)
        value.to_h['showName'].to_s
      end

      def global_system_prompt(account_id)
        instruction_text(account_id, PROMPT_SETTING, DEFAULT_PROMPT)
      end

      def rag_answer_rules(account_id)
        instruction_text(account_id, RAG_RULES_SETTING, DEFAULT_RAG_RULES)
      end

      def update!(account_id, show_name:, global_system_prompt:, rag_answer_rules: nil)
        name = show_name.to_s.strip.first(80)
        prompt = global_system_prompt.to_s.strip.first(8_000)
        raise InvalidError, 'The global system prompt cannot be blank.' if prompt.blank?

        write_show_name!(account_id, name)
        write_prompt!(account_id, PROMPT_SETTING, prompt)
        unless rag_answer_rules.nil?
          rules = rag_answer_rules.to_s.strip.first(8_000)
          raise InvalidError, 'The RAG answer rules cannot be blank.' if rules.blank?

          write_prompt!(account_id, RAG_RULES_SETTING, rules)
        end
        payload(account_id)
      end

      private

      def instruction_text(account_id, name, default)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'instruction', name: name)
        value = row && (row.value.presence || row.default_value)
        value.to_h['text'].to_s.presence || default
      end

      def write_show_name!(account_id, name)
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: SHOW_NAME_SETTING)
        current = (row.value.presence || row.default_value).to_h
        config = current.merge('name' => SHOW_NAME_SETTING, 'type' => 'setting',
                               'value' => current.fetch('value', true) != false, 'showName' => name)
        row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      end

      def write_prompt!(account_id, name, prompt)
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'instruction', name: name)
        current = (row.value.presence || row.default_value).to_h
        config = current.merge('name' => name, 'type' => 'instruction', 'text' => prompt)
        row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      end
    end
  end
end
