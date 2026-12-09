# Port of the n8n "Hub Router" workflow: routes an incoming customer message through
# keyword/LLM intent classification, dynamic API spokes, RAG retrieval and handoff,
# then replies to the conversation as the account's AgentBot.
require 'net/http'
require 'uri'
require 'json'
require 'shellwords'

module Ai
  class HubRouter
    MS_REGEX = /\b(apa|awak|anda|khabar|selamat|terima kasih|boleh|dengan|kalau|nak|saya|tak|macam mana)\b/i
    AFFIRMATIVE_REGEX = /\b(yes|yeah|yup|sure|please do|go ahead|ya|boleh|baik|setuju)\b/i
    SLASH_CMD_REGEX = %r{^/[A-Za-z0-9_]+(\s|$)}
    CANCEL_REGEX = /\A(no|nope|nah|no thanks|no thank you|not now|cancel|cancelled|canceled|never ?mind|forget it|forget about it|stop|abort|quit|exit|batal|tak|tidak|tak nak|tak perlu|jangan|sudah|cukup|取消|不要|不用|不用了|算了|算了吧|不|否|停止|退出)\z/i
    CUSTOMER_CONTEXT_KEYS = Ai::CustomerPhone::PLACEHOLDERS

    attr_reader :trace, :unanswered

    def initialize(account_id:, conversation_id:, inbox_id:, question:, custom_attributes: {}, history: nil, dry_run: false,
                   pending_spoke: nil, source_message_id: nil, gap_origin: nil, skip_intent: false, extra_context: nil,
                   customer_phone: nil)
      @account_id = account_id
      @conversation_id = conversation_id
      @inbox_id = inbox_id
      @question_raw = question.to_s.strip.slice(0, 2000)
      @custom_attributes = custom_attributes || {}
      @history_override = history
      @dry_run = dry_run
      @gap_origin = gap_origin
      @skip_intent = skip_intent
      @extra_context = extra_context.to_s.strip.presence
      @pending_spoke_override = pending_spoke.presence
      @pending_spoke_after = @pending_spoke_override
      @source_message_id = source_message_id
      @customer_phone = Ai::CustomerPhone.normalize(customer_phone)
      @trace = { customer_phone_present: @customer_phone.present? }
      @unanswered = nil
    end

    def call
      @cfg = HubConfig.load(@account_id)
      @chatwoot = ChatwootClient.new(base_url: @cfg[:tenant][:chatwoot_base_url],
                                     bot_token: @cfg[:tenant][:bot_api_token],
                                     agent_token: @cfg[:tenant][:agent_api_token])
      @history = load_history

      @question = scrub_pii(@question_raw)
      classify_intent
      @route = resolve_route

      result = if %w[direct handoff].include?(@route)
                 normalize_direct
               else
                 spoke_or_rag
               end

      result = apply_agent_gate(result)
      add_ai_only_notice(result)
      finish(result)
    rescue StandardError
      record_llm_error
      raise
    end

    private

    def settings
      @cfg[:settings]
    end

    # `handoffEnabled == false` means AI-only mode: customers are never passed to a human agent.
    def ai_only_mode?
      settings['handoffEnabled'] == false
    end

    def messages
      @cfg[:messages]
    end

    def intents
      @cfg[:intents]
    end

    def llm(role)
      @llm ||= {}
      @llm[role] ||= LlmClients.for(@cfg, role, debug: settings['is_debug'] == true, account_id: @account_id)
    end

    def connection
      @connection ||= ActiveRecord::Base.connection
    end

    def sanitize(sql, binds = {})
      binds.empty? ? sql : N8nRagRun.sanitize_sql_array([sql, binds])
    end

    # ---- PII ----------------------------------------------------------------

    def scrub_pii(raw)
      return '' if raw.empty?
      return raw unless settings['piiGuardEnabled'] == true

      redacted = PiiGuard.new.redact(raw)
      safe = redacted['safe_text'].to_s
      raise 'PII Guard returned empty safe_text; refusing to send raw PII to external LLMs' if safe.empty?

      safe
    end

    # ---- History ------------------------------------------------------------

    def load_history
      return Array(@history_override).last(4) unless @history_override.nil?

      sql = <<~SQL.squish
        SELECT role, content FROM (
          SELECT id, role, content FROM n8n_chat_history
          WHERE account_id = :account_id AND conversation_id = :conversation_id
          ORDER BY id DESC LIMIT 4
        ) t ORDER BY id
      SQL
      rows = connection.select_all(sanitize(sql, account_id: @account_id, conversation_id: @conversation_id))
      rows.map { |r| { 'role' => r['role'], 'content' => r['content'] } }
    end

    def save_history(reply)
      return if reply.nil? || @dry_run

      connection.execute(sanitize('INSERT INTO n8n_chat_history (account_id, conversation_id, role, content) VALUES (:a, :c, :r, :t)',
                                  a: @account_id, c: @conversation_id, r: 'user', t: @question))
      connection.execute(sanitize('INSERT INTO n8n_chat_history (account_id, conversation_id, role, content) VALUES (:a, :c, :r, :t)',
                                  a: @account_id, c: @conversation_id, r: 'assistant', t: reply))
    end

    # ---- Intent & route -----------------------------------------------------

    # Match a keyword as a whole word/phrase (so "hi" does not match "this").
    # Non-Latin keywords (e.g. Chinese) fall back to substring matching.
    def keyword_match?(question, keyword)
      k = keyword.to_s.downcase
      return false if k.empty?
      return question.include?(k) unless k.match?(/[a-z0-9]/)

      question.match?(/(?<![a-z0-9])#{Regexp.escape(k)}(?![a-z0-9])/i)
    end

    def classify_intent
      @pending_spoke = load_pending_spoke
      q = (@question_raw || @question).to_s.downcase
      hit = intents.find { |i| (i['keywords'] || []).any? { |k| keyword_match?(q, k) } }
      has_dynamic_spokes = @cfg[:spoke_configs].any?
      has_unkeyworded_special = intents.any? do |i|
        !i['default'] && (i['keywords'] || []).empty? && (i['direct'] || i['spoke'])
      end
      can_classify = @question.present? && @cfg[:intent_model].present? && !@skip_intent
      is_slash_cmd = SLASH_CMD_REGEX.match?(@question.to_s.strip)
      @use_llm = @pending_spoke.blank? && !is_slash_cmd && hit.nil? && can_classify &&
                 (has_dynamic_spokes || has_unkeyworded_special)

      @keyword_intent = hit ? hit['name'] : nil
      @intent_source = hit ? 'keyword' : nil
      @intent_list = intents.map { |i| "- #{i['name']}: #{i['description']}" }.join("\n")
      @spoke_list = @cfg[:spoke_configs].map { |name, s| spoke_prompt_entry(name, s) }.join("\n")
      @intent_llm_body = {
        models: intent_models,
        temperature: 0, max_tokens: spoke_limits['maxIntentOutputTokens'], reasoning: { enabled: false }
      }
    end

    def intent_models
      override = @cfg[:model_providers].to_h['intent'].to_h['model'].presence
      return [override] if override

      @cfg[:intent_model] ? Array(@cfg[:intent_model]['models']) : []
    end

    def resolve_intent
      names = intents.map { |i| i['name'] }
      intent = @keyword_intent
      if intent.nil? && @use_llm
        @intent_llm_content = String(ask_intent_llm)
        raw = @intent_llm_content
        match = raw[/"intent"\s*:\s*"([a-z_]+)"/i, 1] || raw[Regexp.new("\\b(#{names.join('|')})\\b")]
        if match && names.include?(match)
          intent = match
          @intent_source = 'llm'
        end
      end
      intent || @cfg[:default_intent]
    end

    def ask_intent_llm
      global_instr = @cfg[:instructions]['global_system_prompt'].to_s
      classifier_prefix = global_instr.present? ? "#{global_instr}\n\n" : ''
      tool_rules = if @cfg[:spoke_configs].any?
                     "\nAPI tools:\n#{@spoke_list}\nSet spoke to a tool name only when the message clearly requests that tool; otherwise use \"none\"."
                   else
                     "\nThere are no API tools; set spoke to \"none\"."
                   end
      body = @intent_llm_body.merge(
        response_format: { type: 'json_object' },
        messages: [
          { role: 'system', content: "#{classifier_prefix}Classify the customer message and optionally select one API tool.\nIntents:\n#{@intent_list}#{tool_rules}\nReply with ONLY JSON: {\"intent\":\"<intent name>\",\"spoke\":\"<tool name or none>\"}" },
          { role: 'user', content: @question }
        ]
      )
      @intent_llm_body = body
      llm('intent').chat(body).dig('choices', 0, 'message', 'content').to_s
    end

    def resolve_route
      ai_enabled = settings['aiBotEnabled'] != false
      confirm_needed = settings['confirmBeforeHandoff'] != false
      pending_handoff = !!@custom_attributes['pending_handoff']
      q0 = @question.to_s.downcase.strip
      is_affirmative = AFFIRMATIVE_REGEX.match?(q0) || /\A(ok(ay)?|y|是|好|可以)\z/i.match?(q0) || /(是的|可以|好的)/.match?(q0)
      ai_only = ai_only_mode?
      @resolved_pending_handoff = !ai_only && pending_handoff && is_affirmative
      @clear_pending_handoff = pending_handoff && (ai_only || !is_affirmative)
      force_handoff = !ai_only && (!ai_enabled || @resolved_pending_handoff)

      @intent = resolve_intent
      rule = intents.find { |i| i['name'] == @intent } || {}
      spoke = rule['spoke'] ? @cfg[:spokes][rule['spoke']] : nil
      is_slash = SLASH_CMD_REGEX.match?(@question.to_s.strip)
      @direct_message = rule['directMessage']
      @direct_reply = rule['directReply'].presence
      @human_requested = ai_only && rule['directMessage'] == 'handoff'

      if force_handoff
        'handoff'
      elsif @human_requested
        'rag'
      elsif is_slash
        'rag'
      elsif @pending_spoke.present?
        'rag'
      elsif rule['direct']
        'direct'
      elsif spoke && spoke['workflowId'] && !spoke['workflowId'].to_s.start_with?('__')
        'spoke'
      else
        'rag'
      end
    end


    # ---- Normalization ------------------------------------------------------

    def detect_lang(text)
      return 'zh' if text.to_s =~ /[\u4e00-\u9fff]/

      text.to_s =~ MS_REGEX ? 'ms' : 'en'
    end

    def pick_msg(msg, text)
      return msg if msg.is_a?(String)
      return '' unless msg.is_a?(Hash)

      msg[detect_lang(text)] || msg['en'] || ''
    end

    # Ruby treats '' as truthy while JS does not; this mirrors `pickMsg(...) || default`.
    def pick_or(msg, text, default)
      value = pick_msg(msg, text)
      value.nil? || value.to_s.empty? ? default : value
    end

    def result_base
      {
        reply: '', reply_core: '', handoff: false, source: nil,
        set_pending_flag: false, clear_pending_flag: @clear_pending_handoff || false,
        handoff_attempted: false, intent: @intent, intent_source: @intent_source,
        account_id: @account_id, conversation_id: @conversation_id, question: @question
      }
    end

    # Unified handoff gate shared by every branch (mirrors Normalize reply).
    def apply_handoff_gate(result, wants_handoff)
      result[:handoff_attempted] = wants_handoff
      if wants_handoff
        if settings['handoffEnabled'] == false
          result[:reply] = pick_or(messages['cannotHelp'] || messages['fallback'], @question, 'I am sorry, I cannot answer that question.')
          result[:clear_pending_flag] = true
        elsif @resolved_pending_handoff || settings['confirmBeforeHandoff'] == false
          result[:reply] = pick_or(messages['handoff'] || messages['fallback'], @question, 'Sure, let me connect you with a human agent. One moment please...')
          result[:handoff] = true
          result[:clear_pending_flag] = true
        else
          result[:reply] = pick_or(messages['handoffConfirm'] || messages['fallback'], @question, "I'm sorry, I couldn't find an answer to that. Would you like me to connect you with a human agent? (reply yes/no)")
          result[:set_pending_flag] = true
        end
      end
      result[:reply_core] = result[:reply]
      add_disclaimer(result)
      result
    end

    def add_disclaimer(result)
      return if settings['showAiDisclaimer'] == false || result[:reply].blank?

      has_prior_assistant = (@history || []).any? { |h| h['role'] == 'assistant' }
      return if has_prior_assistant

      dmsg = messages['aiDisclaimer']
      disclaimer = dmsg.is_a?(String) ? dmsg : dmsg.to_h['fallback'].to_s
      result[:reply] = "#{result[:reply]}\n\n#{disclaimer}" if disclaimer.present?
    end

    def normalize_direct
      result = result_base
      wants_handoff = false
      if @route == 'handoff'
        wants_handoff = true
        result[:source] = @resolved_pending_handoff ? 'handoff-confirmed' : 'handoff-forced'
      else
        result[:reply] = @direct_reply || pick_or(messages[@direct_message] || messages['greeting'], @question, 'Hi! How can I help you today?')
        result[:source] = 'direct'
        if @direct_message == 'handoff'
          wants_handoff = true
          result[:source] = 'handoff-intent'
        end
      end
      apply_handoff_gate(result, wants_handoff)
    end


    # ---- Spoke + RAG routing -------------------------------------------------

    # Returns a normalized result when a dynamic API spoke is engaged, or nil to fall through to RAG.
    def spoke_or_rag
      spoke_result = run_dynamic_spoke
      return spoke_result if spoke_result

      # Legacy sub-workflow spokes (route == 'spoke') are no longer supported; fall through to RAG.
      rag_or_cache
    end

    def run_dynamic_spoke
      prep = spoke_prep
      if prep[:cancel]
        save_spoke_pending('', 'clear')
        return nil
      end
      return nil if prep[:spoke].blank? && prep[:pending].blank? && !prep[:need_match]

      s2 = spoke_step2(prep)
      return nil unless s2[:spoke_engine]

      s3 = spoke_step3(s2)
      reply = spoke_finalize(s3)
      save_spoke_pending(s3[:spoke], s3[:pending_op])
      @trace[:spoke] = s3[:spoke] if s3[:spoke].present?

      result = result_base
      result[:source] = 'spoke-config'
      result[:reply] = reply.presence || pick_msg(messages['fallback'], @question)
      result[:reply_core] = result[:reply]
      add_disclaimer(result)
      result
    end

    def load_pending_spoke
      return @pending_spoke_override if @dry_run

      sql = <<~SQL.squish
        SELECT spoke_name FROM n8n_spoke_pending
        WHERE account_id = :account_id AND conversation_id = :conversation_id
          AND created_at > now() - interval '30 minutes'
        LIMIT 1
      SQL
      connection.select_value(sanitize(sql, account_id: @account_id, conversation_id: @conversation_id))
    end

    def spoke_prep
      all = @cfg[:spoke_configs]
      pending = load_pending_spoke

      norm = @question.to_s.downcase.gsub(/\s+/, ' ').strip.sub(/[.!?,;:。！？、]+\z/, '')
      return { need_match: false, spoke: '', pending: '', cancel: true } if CANCEL_REGEX.match?(norm)
      return { need_match: false, spoke: '', pending: '' } if all.empty?

      sm = @question.to_s.strip.match(%r{^/([A-Za-z0-9_]+)(?:\s+([\s\S]*))?$})
      if sm
        name = all.keys.find { |n| n.downcase == sm[1].downcase }
        return { need_match: false, spoke: name.to_s, pending: '', slash: true, args: (sm[2] || '').strip } if name
      end
      return { need_match: false, spoke: pending.to_s, pending: pending } if pending.present? && all.key?(pending)

      if @use_llm
        selected = ''
        begin
          text = @intent_llm_content.to_s
          a = text.index('{')
          b = text.rindex('}')
          selected = JSON.parse(text[a..b])['spoke'].to_s if a && b
        rescue StandardError
          selected = ''
        end
        return { need_match: false, spoke: all.key?(selected) ? selected : '', pending: '' }
      end

      list = all.map { |n, s| spoke_prompt_entry(n, s) }.join("\n")
      rule_hint = keyword_intent_description.present? ? "\nThe message matched topic \"#{@keyword_intent}\": #{keyword_intent_description}\n" : ''
      msgs = [{ role: 'system', content: "You route user messages to API tools. Choose by reading each tool's name, description, and AI intent. Available tools:\n#{list}\n#{rule_hint}If the latest user message clearly asks for something one tool does, answer JSON {\"spoke\":\"<tool name>\"}; otherwise {\"spoke\":\"none\"}. Reply with JSON only." }] +
             (@history || []).last(2) + [{ role: 'user', content: @question }]
      rest = (@intent_llm_body || {}).reject { |k, _| k.to_s == 'response_format' }
      { need_match: true, spoke: '', pending: '', match_body: rest.merge(messages: msgs, response_format: { type: 'json_object' }) }
    end

    def save_spoke_pending(spoke, op)
      if @dry_run
        @pending_spoke_after = op.to_s == 'set' ? spoke.to_s : nil
        return
      end

      sql = <<~SQL.squish
        WITH del AS (
          DELETE FROM n8n_spoke_pending
          WHERE account_id = :account_id AND conversation_id = :conversation_id AND :op = 'clear'
          RETURNING 1
        )
        INSERT INTO n8n_spoke_pending (account_id, conversation_id, spoke_name)
        SELECT :account_id, :conversation_id, :spoke WHERE :op = 'set'
        ON CONFLICT (account_id, conversation_id) DO UPDATE SET spoke_name = EXCLUDED.spoke_name, created_at = now()
      SQL
      connection.execute(sanitize(sql, account_id: @account_id, conversation_id: @conversation_id, spoke: spoke.to_s.delete(','), op: op.to_s))
    end


    def spoke_step2(prep)
      spoke = prep[:pending].presence || prep[:spoke].presence || ''
      if spoke.blank? && prep[:need_match]
        begin
          t = String(ask_spoke_match_llm(prep[:match_body]))
          a = t.index('{')
          b = t.rindex('}')
          spoke = JSON.parse(t[a..b])['spoke'].to_s if a && b
        rescue StandardError
          spoke = ''
        end
      end
      sc = @cfg[:spoke_configs][spoke]
      return { spoke_engine: false } unless sc

      tpl = sc['api_template'].to_s
      global_vars = (@cfg[:global_vars] || {}).merge(sc['auth_vars'] || {})
      scoped_vars = fixed_spoke_parameters(sc)
      context_vars = customer_context
      needed = []
      tpl.to_s.gsub(/\\([{}])/, '\1').scan(/\{([A-Za-z0-9_]+)\}/).flatten.uniq.each do |m|
        needed << m unless global_vars.key?(m) || scoped_vars.key?(m) || context_vars.key?(m)
      end
      gp = @cfg[:instructions]['global_system_prompt'].to_s
      rest = ((@intent_llm_body || {}).reject { |k, _| k.to_s == 'response_format' }).merge(max_tokens: spoke_limits['maxLlmOutputTokens'])
      hist = (@history || []).last(4)
      req_ins = sc['ai_data_request_instruction'].to_s.strip

      action = nil
      llm_body = nil
      preset_params = nil
      json_args = nil
      if prep[:slash] && prep[:args].present?
        begin
          j = JSON.parse(prep[:args])
          json_args = j if j.is_a?(Hash)
        rescue StandardError
          json_args = nil
        end
      end
      if json_args && needed.any?
        params = needed.include?('data') ? (json_args.key?('data') ? json_args : { 'data' => json_args }) : json_args
        missing = needed.reject { |k| params[k].present? }
        if missing.empty?
          action = 'call'
          preset_params = params
        end
      end
      if action.nil?
        if prep[:slash] && prep[:args].present? && needed.length == 1 && needed[0] != 'data'
          action = 'call'
          preset_params = { needed[0] => prep[:args] }
        elsif prep[:slash] && prep[:args].present? && needed.any?
          action = 'extract'
          llm_body = rest.merge(response_format: { type: 'json_object' },
                                messages: [{ role: 'system', content: spoke_extract_prompt(sc, tpl, needed, req_ins) }, { role: 'user', content: prep[:args] }])
        elsif needed.empty?
          action = 'call'
        else
          action = 'extract'
          llm_body = rest.merge(response_format: { type: 'json_object' },
                                messages: [{ role: 'system', content: spoke_extract_prompt(sc, tpl, needed, req_ins, from_conversation: true) }] + hist + [{ role: 'user', content: @question }])
        end
      end
      Rails.logger.info("[Ai::HubSpoke] conv=#{@conversation_id} spoke=#{spoke} action=#{action} needed=#{needed.inspect}")
      { spoke_engine: true, spoke: spoke, action: action, needed: needed, llm_body: llm_body, preset_params: preset_params }
    end

    def spoke_prompt_entry(name, spoke)
      lines = ["- #{name}"]
      description = spoke['description'].to_s.strip
      intent = spoke['ai_intent_instruction'].to_s.strip
      lines << "  Description: #{description}" if description.present?
      lines << "  AI intent: #{intent}" if intent.present?
      lines.join("\n")
    end

    def spoke_extract_prompt(sc, tpl, needed, req_ins, from_conversation: false)
      subject = from_conversation ? 'the conversation' : 'the text'
      description = sc['description'].to_s.strip.presence || '(none)'
      intent = sc['ai_intent_instruction'].to_s.strip.presence || '(none)'
      "Extract API call parameters from #{subject}. Service name: #{sc['name']}. Description: #{description}. " \
        "AI intent: #{intent}. API template: #{tpl}. " \
        "Needed parameters: #{needed.join(', ')}. A parameter named data must be a JSON object built from the described fields. " \
        "Field details: #{req_ins} Reply JSON only: {\"params\":{<name>:<value>},\"missing\":[<needed names not provided>],\"ask\":\"short friendly message in the user language asking only for the missing values\"}"
    end

    def ask_spoke_match_llm(match_body)
      llm('intent').chat(match_body).dig('choices', 0, 'message', 'content').to_s
    end

    def ask_spoke_llm(body)
      llm('intent').chat(body).dig('choices', 0, 'message', 'content').to_s
    end


    def spoke_step3(s2)
      sc = @cfg[:spoke_configs][s2[:spoke]]
      out = ->(reply, pending_op, extra = {}) do
        { spoke: s2[:spoke], account_id: @account_id, conversation_id: @conversation_id,
          need_out_llm: false, reply: reply, pending_op: pending_op }.merge(extra)
      end

      llm_text = s2[:llm_body] ? String(ask_spoke_llm(s2[:llm_body])) : ''
      return out.call(llm_text.presence || 'Please provide the required details.', 'set') if s2[:action] == 'ask'

      params = s2[:preset_params] || {}
      if s2[:action] == 'extract'
        begin
          a = llm_text.index('{')
          b = llm_text.rindex('}')
          j = JSON.parse(llm_text[a..b])
          params = j['params'] || {}
          if s2[:needed].include?('data') && params['data'].blank?
            other = params.reject { |k, _| k == 'data' }
            params = params.merge('data' => other) if other.any?
          end
          missing = s2[:needed].reject { |k| params[k].present? }
          return out.call(j['ask'].presence || "Please provide: #{missing.join(', ')}", 'set') if missing.any?
        rescue StandardError
          return out.call('Sorry, could you please provide the details again?', 'set')
        end
      end

      Rails.logger.info("[Ai::HubSpoke] conv=#{@conversation_id} spoke=#{s2[:spoke]} params=#{params.keys.inspect}")
      scoped_vars = fixed_spoke_parameters(sc)
      context_vars = customer_context.reject { |key, _| scoped_vars.key?(key) }
      vars = (@cfg[:global_vars] || {}).merge(scoped_vars).merge(params).merge(context_vars).merge(sc['auth_vars'] || {})
      request = N8n::SpokeRequest.build(sc['api_template'], vars)
      limits = spoke_limits
      unavailable = 'Sorry, this service is not available.'
      return out.call(unavailable, 'clear') unless spoke_url_allowed?(request[:url])
      return out.call(unavailable, 'clear') if request[:body].to_s.length > limits['maxRequestChars']

      result = N8n::SpokeRequest.perform(request, max_bytes: limits['maxResponseKb'] * 1024)
      return out.call(unavailable, 'clear') if result.too_large

      data = result.data.nil? ? { 'raw' => result.raw } : result.data

      get = ->(obj, path) { path.split('.').reduce(obj) { |acc, k| acc.is_a?(Hash) ? acc[k] : nil } }
      tpl_out = sc['output_template'].to_s
      fb = if tpl_out.present?
             tpl_out.gsub(/\{([A-Za-z0-9_.]+)\}/) do
               path = Regexp.last_match(1)
               v = get.call(data, path)
               v.nil? ? Regexp.last_match(0) : (v.is_a?(Hash) || v.is_a?(Array) ? JSON.generate(v) : v.to_s)
             end
           else
             JSON.generate(data)
           end
      ins = sc['ai_output_instruction'].to_s.strip
      return out.call(fb, 'clear') if ins.blank?

      gp = @cfg[:instructions]['global_system_prompt'].to_s
      rest = ((@intent_llm_body || {}).reject { |k, _| k.to_s == 'response_format' }).merge(max_tokens: spoke_limits['maxLlmOutputTokens'])
      request_line = params.present? ? "Request parameters: #{JSON.generate(params)}\n" : ''
      api_json, = Ai::SpokeLimits.truncate_for_llm(JSON.generate(data), limits)
      out_body = rest.merge(messages: [
                              { role: 'system', content: "#{gp}\n\n#{ins}" },
                              { role: 'user', content: "User message: #{@question}\n#{request_line}API response JSON: #{api_json}" }
                            ])
      out.call(nil, 'clear', need_out_llm: true, out_body: out_body, fallback_reply: fb)
    end

    def spoke_finalize(s3)
      reply = s3[:fallback_reply].presence || s3[:reply].to_s
      if s3[:need_out_llm]
        t = String(ask_spoke_llm(s3[:out_body])).strip
        reply = t if t.present?
      end
      reply
    end

    def spoke_url_allowed?(url)
      N8n::SpokeUrlGuard.allowed?(url, account_id: @account_id)
    end

    def spoke_limits
      @spoke_limits ||= Ai::SpokeLimits.for(@account_id)
    end

    # A blank value means "let the AI ask for it" only when the parameter is marked required;
    # blank optional parameters stay as empty values and are never requested.
    def fixed_spoke_parameters(spoke)
      required = Array(spoke['required_parameters']).map(&:to_s)
      (spoke['parameters'] || {}).reject do |key, value|
        Ai::CustomerPhone.reference?(value) || (value.to_s.strip.empty? && required.include?(key.to_s))
      end
    end

    # Reserved customer context filled by the WhatsApp contact. It is merged last
    # so an AI-extracted value cannot replace the real customer's phone number.
    def customer_context
      return {} if @customer_phone.blank?

      CUSTOMER_CONTEXT_KEYS.index_with { @customer_phone }
    end


    # ---- RAG & cache --------------------------------------------------------

    def rag_or_cache
      if @cfg[:sites].empty?
        Rails.logger.info("[Ai::HubRouter] no enabled RAG sources conv=#{@conversation_id}; skipping knowledge base")
        return disabled_rag_fallback
      end

      cache_enabled = settings['cacheEnabled'] != false && !@dry_run && !spoke_related?
      vector = nil

      if cache_enabled
        cache_question = strip_leading_mentions(@question)
        embedding = embed_question(cache_question)
        return empty_rag_fallback('empty_question') if embedding.nil?

        vector = embedding_vector(embedding)
        @cache_key = cache_key(cache_question, embedding)
        answer = check_cache(@cache_key[:hash], vector)
        return cached_result(answer) if answer.present?
      end

      return empty_rag_fallback('no_docs') unless rag_docs_exist?

      query = rag_search_query
      vector = nil if query != @question
      vector ||= embedding_vector(embed_question(query))
      rag_answer_with_retry(vector)
    end

    # Retrieval text: the matched rule's name and description replace the customer's wording.
    def rag_search_query
      hint = keyword_intent_description
      hint ? "#{@keyword_intent.to_s.tr('_', ' ')}: #{hint}" : @question
    end

    # Description of the keyword rule that matched; guides retrieval and the answer.
    def keyword_intent_description
      return nil unless @intent_source == 'keyword'

      rule = intents.find { |i| i['name'] == @keyword_intent }
      rule && rule['description'].to_s.strip.presence
    end

    def rag_docs_exist?
      connection.select_value(sanitize('SELECT EXISTS (SELECT 1 FROM n8n_docs WHERE account_id = :a LIMIT 1)', a: @account_id))
    end

    def rag_answer_with_retry(vector)
      attempt = 0
      widen = false
      loop do
        raw = ask_rag_llm(vector, widen: widen)
        result = normalize_rag_reply(raw, attempt)
        if !result[:retry] && !widen && hybrid_search? && raw.to_s.include?('NO_ANSWER')
          # One wider retrieval (more chunks + keyword matches) before giving up; clear the gap recorded by the first miss.
          widen = true
          attempt += 1
          @unanswered = nil
          next
        end
        return result unless result[:retry]

        attempt += 1
      end
    end

    def hybrid_search?
      config = settings['knowledge_gap_ai']
      config.is_a?(Hash) && config['hybridSearch'] == true
    end

    def ask_rag_llm(vector, widen: false)
      rows = retrieve_context(vector, widen: widen)
      @trace[:rag_context_count] = rows.length
      context = ([@extra_context] + rows.map { |r| r['content'] }).reject(&:blank?).join("\n\n---\n\n")
      text = llm('chat').chat(build_rag_prompt(context)).dig('choices', 0, 'message', 'content').to_s
      if text.strip.empty?
        Rails.logger.warn("[Ai::HubRouter] empty RAG answer conv=#{@conversation_id} rows=#{rows.length}")
      end
      text
    end

    def retrieve_context(vector, widen: false)
      table = @cfg[:n8n_rag]['table'].presence || 'n8n_docs'
      top_k = @cfg[:n8n_rag]['topK'] || 4
      top_k = [top_k.to_i * 2, 8].max if widen
      sites = @cfg[:sites].map { |s| s['source_key'].presence || s['url'].to_s }.reject(&:blank?)
      sql = "SELECT \"pageContent\" AS content, metadata->>'source' AS source FROM #{connection.quote_table_name(table)} " \
            'WHERE account_id = :a'
      binds = { a: @account_id, vector: vector_literal(vector), k: top_k }
      if sites.any?
        sql += " AND metadata->>'site' = ANY(string_to_array(:sites, ','))"
        binds[:sites] = sites.join(',')
      end
      sql += ' ORDER BY embedding <=> :vector::vector LIMIT :k'
      rows = connection.select_all(sanitize(sql, binds)).to_a
      rows = merge_keyword_rows(rows, table, sites) if hybrid_search?
      @trace[:rag_sources] = rows.map { |r| r['source'] }.compact.uniq
      rows
    end

    # Adds up to two exact-keyword chunks that vector ranking missed (names, codes, numbers).
    def merge_keyword_rows(rows, table, sites)
      keyword = Ai::KeywordSearch.search(account_id: @account_id, question: rag_search_query, table: table, sites: sites, limit: 4)
      extra = keyword.reject { |r| rows.any? { |row| row['content'] == r['content'] } }.first(2)
      rows + extra.map { |r| r.slice('content', 'source') }
    end

    def build_rag_prompt(context)
      global_instr = @cfg[:instructions]['global_system_prompt'] || 'You are the customer assistant replying on WhatsApp.'
      rag_rules = @cfg[:instructions]['rag_answer_rules'] || 'Answer ONLY with information found in the CONTEXT below, which comes from our knowledge sources.'
      hint = keyword_intent_description
      intent_line = hint ? "\n\nTOPIC OF THE QUESTION (#{@keyword_intent}): #{hint}" : ''
      system_prompt = "#{global_instr}\n\nSTRICT RULES:\n#{rag_rules}#{intent_line}\n\nCONTEXT:\n------------\n#{context}\n------------"
      {
        model: @cfg[:n8n_rag]['chatModel'],
        temperature: 0,
        max_tokens: settings['maxAnswerTokens'] || 1200,
        reasoning: { enabled: false },
        messages: [
          { role: 'system', content: system_prompt },
          { role: 'user', content: @question }
        ]
      }
    end

    def normalize_rag_reply(text, run_index)
      result = result_base
      result[:source] = 'n8n-rag'
      a = String(text).gsub(/<think>[\s\S]*?<\/think>/i, '').strip
      leak = /thinking process|\*\*analy[sz]e|^analysis\b|the user (is asking|asks|wants|wrote)|^(okay|ok|alright|hmm|so)\b[,.]?\s+(the user|let me|i need|i should)|\blet me (check|look|see|think)\b|looking at the (provided )?context|from \[\d+\]:|\bcontext snippets?\b/i
      classifier = /^\s*(user|response|prompt)\s+safety\s*:/im.match?(a) || /^\s*(safe|unsafe)(\s*[\n,].*)?$/i.match?(a)
      max_chars = settings['maxAnswerChars'] || 5000
      broken = broken_rag_answer?(a, max_chars, leak, classifier)
      result[:retry] = broken && run_index < 2
      handoff = answer_handoff?(broken, a)
      result[:reply] = format_rag_reply(a) unless handoff
      track_unanswered(reason_for_rag_answer(a, broken, leak, classifier, max_chars), run_index + 1) unless result[:retry]
      apply_handoff_gate(result, handoff)
    end

    def broken_rag_answer?(answer, max_chars, leak, classifier)
      answer.empty? || answer.length > max_chars || leak.match?(answer) || classifier
    end

    def answer_handoff?(broken, answer)
      broken || answer.include?('NO_ANSWER')
    end

    def format_rag_reply(answer)
      answer.gsub(/\*\*(.+?)\*\*/, '*\1*').gsub(/^\#{1,6}\s+/, '')
    end

    def reason_for_rag_answer(answer, broken, leak, classifier, max_chars)
      return 'empty_response' if answer.empty?
      return 'answer_too_long' if answer.length > max_chars
      return 'reasoning_leak' if leak.match?(answer) || classifier
      return 'model_no_answer' if answer.include?('NO_ANSWER')
      return nil unless broken

      'empty_response'
    end

    # Remembers the final failed attempt. Retries overwrite it, so persistence
    # sees exactly one reason per reply.
    def track_unanswered(reason, attempts)
      return unless reason

      reason = 'no_context' if reason == 'model_no_answer' && @trace[:rag_context_count].to_i.zero?
      @unanswered = {
        reason: reason,
        attempts: attempts,
        context_count: @trace[:rag_context_count].to_i,
        rag_sources: Array(@trace[:rag_sources]).compact,
        handoff_requested: true
      }
    end

    def empty_rag_fallback(reason = 'no_docs')
      result = normalize_rag_reply('NO_ANSWER', 0)
      track_unanswered(reason, 1) if @unanswered
      result
    end

    # All RAG sources are disabled: do not use the index or cache, go straight to
    # the handoff/cannot-help gate.
    def disabled_rag_fallback
      result = normalize_rag_reply('NO_ANSWER', 0)
      result[:source] = 'no-rag'
      track_unanswered('no_rag_sources', 1) if @unanswered
      result
    end

    def cached_result(answer)
      result = result_base
      result[:source] = 'cache'
      result[:reply] = answer.to_s.strip
      result[:reply_core] = result[:reply]
      add_disclaimer(result)
      result
    end


    # ---- Embedding & cache helpers -----------------------------------------

    def embed_question(text)
      input = text.to_s.gsub(/<[A-Z_]+_\d+>/, '').strip
      return nil if input.empty?

      llm('embedding').embeddings(@cfg[:n8n_rag]['embeddingModel'], input)
    end

    def embedding_vector(embedding)
      emb = embedding&.dig('data', 0, 'embedding')
      raise 'no embedding returned' unless emb.is_a?(Array) && emb.any?

      Ai::EmbeddingNormalizer.normalize(emb)
    end

    def vector_literal(vector)
      "[#{vector.map { |x| x.is_a?(Numeric) ? x : 0 }.join(',')}]"
    end

    # "@bot what is X" and "what is X" are the same question, so mentions must not split the cache.
    def strip_leading_mentions(question)
      stripped = question.to_s.sub(/\A(\s*@\S+)+\s*/, '')
      stripped.presence || question.to_s
    end

    # Matches the JS FNV-1a-style 32-bit hash used by the old n8n cache key.
    def cache_key(question, embedding)
      normalized = question.to_s.strip.downcase.gsub(/\s+/, ' ')
      {
        hash: fnv_hash(normalized),
        vector: embedding_vector(embedding),
        question: question
      }
    end

    def fnv_hash(str)
      h1 = 0xdeadbeef
      h2 = 0x41c6ce57
      str.each_codepoint do |ch|
        h1 = imul(h1 ^ ch, 0x9e3779b1)
        h2 = imul(h2 ^ ch, 0x5f356495)
      end
      h1 = imul(h1 ^ (h1 >> 16), 0x85ebca6b) ^ imul(h2 ^ (h2 >> 13), 0xc2b2ae35)
      h2 = imul(h2 ^ (h2 >> 16), 0x85ebca6b) ^ imul(h1 ^ (h1 >> 13), 0xc2b2ae35)
      h1.to_s(16).rjust(8, '0') + h2.to_s(16).rjust(8, '0')
    end

    def imul(a, b)
      (a * b) & 0xffffffff
    end

    def check_cache(hash, vector)
      expiry = settings['cacheExpiryHours'] || 168
      sql = <<~SQL.squish
        SELECT c.answer, c.question_hash
        FROM (SELECT 1) AS dummy
        LEFT JOIN LATERAL (
          SELECT answer, question_hash,
            CASE WHEN question_hash = :hash THEN 0 ELSE (embedding <=> :vector::vector) END AS distance
          FROM n8n_qa_cache
          WHERE account_id = :account_id
            AND (question_hash = :hash OR (embedding <=> :vector::vector) < 0.05)
            AND created_at > now() - (:expiry * interval '1 hour')
          ORDER BY distance ASC LIMIT 1
        ) c ON true
      SQL
      row = connection.select_one(sanitize(sql, hash: hash, vector: vector_literal(vector), account_id: @account_id, expiry: expiry))
      return nil if row.blank? || row['answer'].blank?

      bump_cache_hit(row['question_hash'])
      row['answer']
    end

    def bump_cache_hit(hash)
      connection.execute(sanitize('UPDATE n8n_qa_cache SET hits = hits + 1, last_used_at = now() WHERE account_id = :a AND question_hash = :h',
                                  a: @account_id, h: hash))
    end

    def upsert_cache(key, answer)
      sql = <<~SQL.squish
        INSERT INTO n8n_qa_cache (account_id, question_hash, question_text, embedding, answer)
        VALUES (:a, :hash, :qtext, :vector::vector, :answer)
        ON CONFLICT (account_id, question_hash) DO UPDATE
          SET answer = EXCLUDED.answer, question_text = EXCLUDED.question_text, created_at = now(), last_used_at = now()
      SQL
      connection.execute(sanitize(sql, a: @account_id, hash: key[:hash], qtext: key[:question],
                                       vector: vector_literal(key[:vector]), answer: answer))
    end

    # Answers that involve an API spoke depend on live data, so they are never read from or written to the cache.
    def spoke_related?
      return true if @pending_spoke.present? || @trace[:spoke].present?

      rule = intents.find { |i| i['name'] == @intent } || {}
      rule['spoke'].present?
    end

    def cache_rag_result(result)
      return if @dry_run
      return if spoke_related?
      return if settings['cacheEnabled'] == false
      return if @route != 'rag'
      return if %w[spoke-config cache].include?(result[:source])
      return if result[:handoff_attempted] || result[:reply].blank?
      return unless @cache_key

      upsert_cache(@cache_key, result[:reply_core].presence || result[:reply])
    end


    # ---- Agent gate & finish -----------------------------------------------

    # Tells customers who asked for a person that only the AI assistant is available.
    def add_ai_only_notice(result)
      return unless @human_requested && result[:reply].present?

      notice = pick_or(messages['aiOnlyNotice'], @question,
                       "I'm the AI assistant and can't transfer you to a person, but I'll do my best to help.")
      result[:reply] = "#{notice}\n\n#{result[:reply]}"
    end

    def apply_agent_gate(result)
      gate_on = settings['handoffWhenAgentOnline'] == true
      if result[:handoff] && gate_on
        agents = fetch_agents
        online = agents.count { |a| a['availability_status'] == 'online' }
        if online.zero?
          result[:reply] = pick_or(messages['noAgentAvailable'], @question, 'Our human agents are not available at the moment. I will keep assisting you here.')
          result[:reply_core] = result[:reply]
          result[:handoff] = false
          result[:set_pending_flag] = false
          result[:clear_pending_flag] = true
          result[:handoff_attempted] = true
          result[:source] = 'no-agent'
        end
      end
      result
    end

    def fetch_agents
      return [] unless @inbox_id

      response = @chatwoot.inbox_members(@account_id, @inbox_id)
      body = JSON.parse(response.body.to_s)
      Array(body['payload'])
    rescue StandardError
      []
    end

    def finish(result)
      @trace = (@trace || {}).merge(
        intent: @intent,
        intent_source: @intent_source,
        route: @route,
        source: result[:source],
        handoff: result[:handoff],
        set_pending_flag: result[:set_pending_flag],
        clear_pending_flag: result[:clear_pending_flag],
        pending_spoke: @pending_spoke_after
      )
      Rails.logger.info(
        "[Ai::HubRouter] account=#{@account_id} conv=#{@conversation_id} dry_run=#{@dry_run} " \
        "q=#{@question.to_s.truncate(80).inspect} intent=#{@intent}/#{@intent_source} route=#{@route} " \
        "source=#{result[:source]} handoff=#{result[:handoff]} " \
        "pending_set=#{result[:set_pending_flag]} pending_clear=#{result[:clear_pending_flag]} " \
        "reply_len=#{result[:reply].to_s.length}"
      )

      if @dry_run
        log_unanswered('playground', result) if @gap_origin
        return result.merge(reply: HubConfig.reply_with_show_name(result[:reply], @cfg))
      end

      quota = N8n::AiQuota.consume!(@account_id, reference: quota_reference)
      unless quota[:ok]
        log_unanswered('quota_blocked', result)
        return finish_quota_exceeded(result, quota)
      end

      cache_rag_result(result)

      reply = HubConfig.reply_with_show_name(result[:reply], @cfg)
      @chatwoot.send_message(@account_id, @conversation_id, reply, private: false, in_reply_to: quote_reply? ? @source_message_id : nil)
      log_unanswered(result[:handoff] ? 'handoff' : 'fallback_reply', result)

      if result[:set_pending_flag] || result[:clear_pending_flag]
        @chatwoot.set_custom_attributes(@account_id, @conversation_id, 'pending_handoff' => result[:set_pending_flag])
      end

      if result[:handoff]
        @chatwoot.toggle_status(@account_id, @conversation_id, 'open')
      else
        save_history(result[:reply])
      end

      result.merge(reply: reply)
    end

    def quote_reply?
      return false if @source_message_id.blank?

      inbox = Inbox.find_by(id: @inbox_id)
      inbox&.ai_reply_quote? == true
    rescue StandardError
      false
    end

    # Playground conversation ids are not real conversations.
    def gap_conversation_id
      @gap_origin ? nil : @conversation_id
    end

    def log_unanswered(outcome, result)
      return if @unanswered.blank?

      Ai::UnansweredQueryLogger.log!(@unanswered.merge(
                                       account_id: @account_id,
                                       origin: @gap_origin,
                                       conversation_id: gap_conversation_id,
                                       inbox_id: @inbox_id,
                                       source_message_id: @source_message_id,
                                       question: @question,
                                       outcome: outcome,
                                       intent: @intent,
                                       route: @route,
                                       source: result[:source],
                                       model: (@cfg[:n8n_rag] || {})['chatModel']
                                     ))
    end

    # The job sends its own error handoff. Record the gap first, but only when
    # the question was already scrubbed so raw PII is never persisted.
    def record_llm_error
      return if (@dry_run && !@gap_origin) || @question.blank? || @cfg.blank?

      Ai::UnansweredQueryLogger.log!({
                                       account_id: @account_id,
                                       origin: @gap_origin,
                                       conversation_id: gap_conversation_id,
                                       inbox_id: @inbox_id,
                                       source_message_id: @source_message_id,
                                       question: @question,
                                       reason: 'llm_error',
                                       outcome: 'error',
                                       intent: @intent,
                                       route: @route,
                                       source: @trace[:source],
                                       model: (@cfg[:n8n_rag] || {})['chatModel'],
                                       context_count: @trace[:rag_context_count].to_i,
                                       rag_sources: Array(@trace[:rag_sources]).compact
                                     })
    rescue StandardError => e
      Rails.logger.warn("[Ai::HubRouter] could not record llm_error: #{e.class}: #{e.message}")
    end

    def quota_reference
      return nil if @source_message_id.blank?

      { type: 'message', id: @source_message_id }
    end

    def finish_quota_exceeded(result, quota)
      reply = N8n::AiQuota.exhausted_message(@account_id, @question)
      reply = HubConfig.reply_with_show_name(reply, @cfg)
      @chatwoot.send_message(@account_id, @conversation_id, reply, private: false, in_reply_to: quote_reply? ? @source_message_id : nil)
      @chatwoot.toggle_status(@account_id, @conversation_id, 'open')
      @trace = (@trace || {}).merge(source: 'quota-exceeded', handoff: true)
      result.merge(reply: reply, reply_core: reply, source: 'quota-exceeded', handoff: true,
                   clear_pending_flag: true, quota_mode: quota[:mode])
    end
  end
end
