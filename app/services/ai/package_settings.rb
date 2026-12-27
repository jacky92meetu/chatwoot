# Registry of every per-account AI setting a package manages. Each field reads and writes through the same
# hub settings (and validating services) the per-account AI pages use.
module Ai
  class PackageSettings
    Field = Struct.new(:key, :group, :label, :type, :default, :reader, :writer, :unmanaged_blank, :options, :unit, keyword_init: true)

    LIMIT_SETTING = 'package_limit'.freeze
    PROVIDERS = Ai::ModelProviders::PROVIDERS
    ROUTING = Ai::ModelProviders::ROUTING

    class << self
      def fields
        @fields ||= build_fields.index_by(&:key)
      end

      def defaults
        fields.transform_values(&:default)
      end

      def groups
        fields.values.group_by(&:group)
      end

      def read(account_id, key)
        fields.fetch(key).reader.call(account_id)
      rescue StandardError
        fields.fetch(key).default
      end

      def read_all(account_id)
        fields.keys.index_with { |key| read(account_id, key) }
      end

      def write(account_id, key, value)
        field = fields.fetch(key)
        field.writer.call(account_id, cast(field, value))
      end

      def assign_package(account_id, package_id)
        write_limit(account_id, 'package_id', package_id.to_i)
      end

      # Whether a package value equals the account's current value. Blank model overrides marked unmanaged are ignored.
      def match?(field, package_value, account_value)
        return true if field.unmanaged_blank && [0, ''].include?(cast(field, package_value))

        cast(field, package_value) == cast(field, account_value)
      end

      SECTION_TITLES = { 'intent' => 'Keyword rules / tool routing', 'chat' => 'Answer (chat)', 'embedding' => 'Embedding',
                         'contextual' => 'Contextual retrieval', 'gap' => 'Knowledge gap analysis',
                         'suggest' => 'AI reply suggestion', 'deep' => 'Deep research (knowledge gap)',
                         'rerank' => 'Reranker (RAG chunks & API routing)', 'vision' => 'Vision (image understanding)',
                         'media' => 'Media (video & audio understanding)' }.freeze
      SECTION_ORDER = %w[provider routing model base_url api_key top_k dimensions].freeze
      SHORT_LABELS = { 'provider' => 'Provider', 'base_url' => 'Base URL', 'api_key' => 'API key',
                       'routing' => 'OpenRouter routing', 'model' => 'Model', 'top_k' => 'Top K (0 = leave as is)',
                       'dimensions' => 'Embedding dimensions (0 = provider default)' }.freeze

      # Splits the Models fields into one tidy section per role: [[title, [[field, short label], ...]], ...].
      def model_sections(fields)
        by_role = fields.group_by { |field| field.key.start_with?('model.top_k') ? 'embedding' : field.key.split('.')[1] }
        SECTION_TITLES.filter_map do |role, title|
          rows = by_role[role].to_a.sort_by { |field| SECTION_ORDER.index(field.key.split('.').last) || 99 }
          [title, rows.map { |field| [field, model_field_label(field)] }] if rows.any?
        end
      end

      # Never shows an API key; only whether one is set.
      def display(field, value)
        return '(key set)' if field.type == :secret && value.present?
        return "#{to_display(field, value)} #{field.unit}" if field.unit.present?

        value
      end

      def to_display(field, value)
        return value unless field.unit == 'KB'

        kb = value.to_f / 1024
        kb == kb.to_i ? kb.to_i : kb.round(3)
      end

      def from_display(field, value)
        return value unless field.unit == 'KB'

        (value.to_f * 1024).round
      end

      def cast(field, value)
        case field.type
        when :bool then ActiveModel::Type::Boolean.new.cast(value) == true
        when :int then value.to_s.strip.empty? ? 0 : value.to_i
        when :float then value.to_s.strip.empty? ? 0.0 : value.to_f
        else value.to_s.strip
        end
      end

      private

      def model_field_label(field)
        SHORT_LABELS[field.key.split('.').last] || field.label
      end

      def build_fields
        limit_fields + account_limit_fields + daily_fields + image_fields + media_fields + rag_upload_fields + reindex_fields +
          accuracy_fields + spoke_limit_fields + spoke_routing_fields + model_fields + gap_fields + action_charge_fields + toggle_fields +
          human_takeover_fields
      end

      def field(key, group, label, type, default, reader:, writer:, **extra)
        Field.new(key: key, group: group, label: label, type: type, default: default, reader: reader, writer: writer, **extra)
      end

      def limit_fields
        labels = AiTools::Limits::KEYS.merge('rag_reindex_tokens_per_credit' => 'RAG re-index tokens per credit (credit mode; 0 = default)')
        labels.map do |key, label|
          field(key, 'Package limits (0 = unlimited)', label, :int, AiTools::Limits.default_for(key),
                reader: ->(id) { AiTools::Limits.limit_for(id, key).to_i },
                writer: ->(id, v) { write_limit(id, key, v) })
        end
      end

      def write_limit(account_id, key, value)
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: LIMIT_SETTING)
        values = AiTools::Limits.setting_values(account_id).merge(key => value, 'ai_quota_mode' => 'cycle')
        config = { 'name' => LIMIT_SETTING, 'type' => 'setting', 'value' => values }
        row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      end

      def account_limit_fields
        group = 'Account limits'
        [
          field('account_agents_limit', group, 'Agents limit (0 = leave unchanged)', :int, 0, unmanaged_blank: true,
                reader: ->(id) { account_limit(id, 'agents') },
                writer: ->(id, v) { write_account_limit(id, 'agents', v) }),
          field('account_inboxes_limit', group, 'Inboxes limit (0 = leave unchanged)', :int, 0, unmanaged_blank: true,
                reader: ->(id) { account_limit(id, 'inboxes') },
                writer: ->(id, v) { write_account_limit(id, 'inboxes', v) })
        ]
      end

      def account_limit(account_id, key)
        Account.find(account_id).limits.to_h[key].to_i
      end

      # 0 means "leave the account limit unchanged"; package defaults must not remove a limit.
      def write_account_limit(account_id, key, value)
        limit = value.to_i
        return if limit <= 0

        account = Account.find(account_id)
        account.update!(limits: account.limits.to_h.merge(key => limit))
      end

      def daily_fields
        group = 'Daily limits (0 = unlimited)'
        [
          field('playground_max_per_day', group, 'Playground runs / day', :int, 0,
                reader: ->(id) { Ai::PlaygroundLimit.max_per_day(id) },
                writer: ->(id, v) { Ai::PlaygroundLimit.update!(id, v) }),
          field('spoke_describe_max_per_day', group, 'Spoke "Generate with AI" / day', :int, 0,
                reader: ->(id) { Ai::SpokeDescribeFeature.max_per_day(id) },
                writer: ->(id, v) { Ai::SpokeDescribeFeature.update!(id, max_per_day: v) }),
          field('reply_suggestion_max_per_day', group, 'AI reply suggestions / day', :int, 0,
                reader: ->(id) { Ai::ReplySuggestionFeature.max_per_day(id) },
                writer: ->(id, v) { Ai::ReplySuggestionFeature.update!(id, max_per_day: v) }),
          field('gap_auto_approve_max_per_day', group, 'Knowledge gap auto approvals / day', :int, 0,
                reader: ->(id) { Ai::GapSettings.for(id)['autoApproveMaxPerDay'].to_i },
                writer: ->(id, v) { Ai::GapSettings.update!(id, 'autoApproveMaxPerDay' => v) }),
          field('gap_max_analyses_per_day', group, 'Knowledge gap analyses / day', :int, 0,
                reader: ->(id) { Ai::GapSettings.for(id)['maxAnalysesPerDay'].to_i },
                writer: ->(id, v) { Ai::GapSettings.update!(id, 'maxAnalysesPerDay' => v) })
        ]
      end

      RAG_GROUP = 'RAG settings'.freeze

      def reindex_fields
        [
          field('rag_rerank_enabled', RAG_GROUP, 'RAG rerank retrieval chunks', :bool, false,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['rerankEnabled'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'rerankEnabled' => v) }),
          field('rag_rerank_candidates', RAG_GROUP, 'RAG rerank candidates (2-30)', :int, 10,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['rerankCandidates'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'rerankCandidates' => v) }),
          field('rag_chunk_size', RAG_GROUP, 'RAG chunk size (chars, 200-5000)', :int, 1200,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['chunkSize'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'chunkSize' => v) }),
          field('rag_chunk_overlap', RAG_GROUP, 'RAG chunk overlap (chars)', :int, 200,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['chunkOverlap'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'chunkOverlap' => v) }),
          field('rag_rerank_min_score', RAG_GROUP, 'RAG confidence minimum score (0-1)', :float, 0.6,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['minScore'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'minScore' => v) }),
          field('rag_rerank_min_margin', RAG_GROUP, 'RAG confidence minimum margin (0-1)', :float, 0.02,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['minMargin'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'minMargin' => v) }),
          field('rag_query_expansion_enabled', RAG_GROUP, 'RAG query expansion after NO_ANSWER', :bool, false,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['queryExpansionEnabled'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'queryExpansionEnabled' => v) }),
          field('reindex_cooldown_minutes', RAG_GROUP, 'Re-index: wait between runs (minutes)', :int,
                Ai::ReindexCooldown::DEFAULT_MINUTES,
                reader: ->(id) { Ai::ReindexCooldown.minutes(id) },
                writer: ->(id, v) { Ai::ReindexCooldown.update!(id, v) }),
          field('reindex_schedule', RAG_GROUP, 'Re-index: automatic schedule', :select, Ai::ReindexSchedule::OFF,
                reader: ->(id) { Ai::ReindexSchedule.value(id) }, options: Ai::ReindexSchedule::OPTIONS,
                writer: ->(id, v) { Ai::ReindexSchedule.update!(id, v) }),
          field('reindex_max_runs_per_day', RAG_GROUP, 'Re-index: max runs per day (0 = unlimited)', :int, 0,
                reader: ->(id) { Ai::ReindexCooldown.max_runs_per_day(id) },
                writer: ->(id, v) { Ai::ReindexCooldown.update_max_runs!(id, v) })
        ]
      end

      def accuracy_fields
        [
          field('rag_contextual_retrieval_enabled', RAG_GROUP, 'Add contextual retrieval during indexing', :bool, false,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['contextualRetrievalEnabled'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'contextualRetrievalEnabled' => v) }),
          field('rag_fusion_mode', RAG_GROUP, 'RAG retrieval fusion mode', :select, 'legacy', options: %w[legacy rrf],
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['fusionMode'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'fusionMode' => v) }),
          field('rag_rrf_k', RAG_GROUP, 'RRF rank constant (1-200)', :int, 60,
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['rrfK'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'rrfK' => v) }),
          field('rag_chunk_strategy', RAG_GROUP, 'RAG chunking strategy', :select, 'fixed', options: %w[fixed structured],
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['chunkStrategy'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'chunkStrategy' => v) }),
          field('rag_answer_strictness', RAG_GROUP, 'RAG answer evidence mode', :select, 'default', options: %w[default cited],
                reader: ->(id) { Ai::RagRetrievalSettings.for(id)['answerStrictness'] },
                writer: ->(id, v) { Ai::RagRetrievalSettings.update!(id, 'answerStrictness' => v) })
        ]
      end

      # Superadmin-managed RAG image understanding, applied to the account through the same
      # Ai::RagImageSettings service the AI Hub uses.
      def image_fields
        [
          image_field('image_enabled', 'Image: reading enabled', :bool, true, 'enabled'),
          image_field('image_mode', 'Image: mode', :select, 'vision', 'mode', options: Ai::RagImageSettings::MODES),
          image_field('image_include_alt_text', 'Image: prefer alt text / captions', :bool, true, 'include_alt_text'),
          image_field('image_max_images_per_page', 'Image: max images per page', :int, 5, 'max_images_per_page'),
          image_field('image_max_image_bytes', 'Image: max image size (KB)', :int, 5_242_880, 'max_image_bytes', unit: 'KB'),
          image_field('image_min_image_bytes', 'Image: min image size (KB)', :int, 2_048, 'min_image_bytes', unit: 'KB'),
          image_field('image_prompt', 'Image: vision prompt', :string, Ai::RagImageSettings::DEFAULT_PROMPT, 'prompt')
        ]
      end

      def media_fields
        [
          field('media_video_enabled', RAG_GROUP, 'Media: read video', :bool, false,
                reader: ->(id) { Ai::RagMediaSettings.settings_for(id)['video_enabled'] },
                writer: ->(id, v) { Ai::RagMediaSettings.update!(id, 'video_enabled' => v) }),
          field('media_audio_enabled', RAG_GROUP, 'Media: read audio', :bool, false,
                reader: ->(id) { Ai::RagMediaSettings.settings_for(id)['audio_enabled'] },
                writer: ->(id, v) { Ai::RagMediaSettings.update!(id, 'audio_enabled' => v) }),
          field('media_max_media_per_page', RAG_GROUP, 'Media: max per page', :int, 3,
                reader: ->(id) { Ai::RagMediaSettings.settings_for(id)['max_media_per_page'] },
                writer: ->(id, v) { Ai::RagMediaSettings.update!(id, 'max_media_per_page' => v) }),
          field('media_max_media_bytes', RAG_GROUP, 'Media: max size (KB)', :int, 26_214_400,
                reader: ->(id) { Ai::RagMediaSettings.settings_for(id)['max_media_bytes'] },
                writer: ->(id, v) { Ai::RagMediaSettings.update!(id, 'max_media_bytes' => v) }, unit: 'KB'),
          field('media_prompt', RAG_GROUP, 'Media: transcription prompt', :string, Ai::RagMediaSettings::DEFAULT_PROMPT,
                reader: ->(id) { Ai::RagMediaSettings.settings_for(id)['prompt'] },
                writer: ->(id, v) { Ai::RagMediaSettings.update!(id, 'prompt' => v) })
        ]
      end

      def rag_upload_fields
        [
          field('rag_upload.max_file_bytes', RAG_GROUP, 'Upload: max local file size (KB)', :int, 10.megabytes,
                reader: ->(id) { Ai::RagUploadSettings.settings_for(id)['max_file_bytes'] },
                writer: ->(id, v) { Ai::RagUploadSettings.update!(id, 'max_file_bytes' => v) }, unit: 'KB'),
          field('rag_upload.max_text_bytes', RAG_GROUP, 'Upload: max extracted text size (KB)', :int, 2.megabytes,
                reader: ->(id) { Ai::RagUploadSettings.settings_for(id)['max_text_bytes'] },
                writer: ->(id, v) { Ai::RagUploadSettings.update!(id, 'max_text_bytes' => v) }, unit: 'KB')
        ]
      end

      def image_field(key, label, type, default, setting, **extra)
        field(key, RAG_GROUP, label, type, default, **extra,
              reader: ->(id) { Ai::RagImageSettings.settings_for(id)[setting] },
              writer: ->(id, v) { Ai::RagImageSettings.update!(id, setting => v) })
      end

      def spoke_limit_fields
        Ai::SpokeLimits::DEFAULTS.map do |key, default|
          field("spoke_limit.#{key}", 'API spoke limits', key.underscore.humanize, :int, default,
                reader: ->(id) { Ai::SpokeLimits.for(id)[key] },
                writer: ->(id, v) { Ai::SpokeLimits.update!(id, key => v) })
        end
      end

      def spoke_routing_fields
        labels = { 'enabled' => 'Embedding pre-filter + small-LLM pick enabled', 'rerank' => 'Reranker enabled (needs pre-filter)',
                   'candidates' => 'Embedding candidates (2-30)', 'topK' => 'Candidates sent to the AI (1-10)',
                   'directScore' => 'Direct route score (50-100)', 'directMargin' => 'Direct route margin (0-100)' }
        labels.map do |key, label|
          type = Ai::SpokeRouting::BOOLEANS.include?(key) ? :bool : :int
          field("spoke_routing.#{key}", 'API spoke routing', label, type, Ai::SpokeRouting::DEFAULTS[key],
                reader: ->(id) { Ai::SpokeRouting.for(id)[key] },
                writer: ->(id, v) { Ai::SpokeRouting.update!(id, key => v) })
        end
      end

      def model_fields
        role_fields + [
          model_field('model.intent.model', 'Intent model (blank = default)', false,
                      ->(id) { role_entry(id, 'intent')[:model] }, ->(id, v) { write_role(id, 'intent', 'model' => v) }),
          model_field('model.rerank.model', 'Reranker model for RAG and API routing (blank = default)', false,
                      ->(id) { role_entry(id, 'rerank')[:model] }, ->(id, v) { write_role(id, 'rerank', 'model' => v) }),
          model_field('model.chat.model', 'Chat (answer) model (blank = leave as is)', true,
                      ->(id) { rag_engine(id)['chatModel'].to_s }, ->(id, v) { write_engine(id, 'chatModel' => v) }),
          model_field('model.contextual.model', 'Contextual retrieval model (blank = default)', false,
                      ->(id) { role_entry(id, 'contextual')[:model] },
                      ->(id, v) { write_role(id, 'contextual', 'model' => v) }),
          model_field('model.embedding.model', 'Embedding model (blank = leave as is)', true,
                      ->(id) { rag_engine(id)['embeddingModel'].to_s }, ->(id, v) { write_engine(id, 'embeddingModel' => v) }),
          field('model.embedding.dimensions', 'Models', 'Embedding dimensions (0 = provider default)', :int, 0,
                unmanaged_blank: true,
                reader: ->(id) { rag_engine(id)['embeddingDimensions'].to_i },
                writer: ->(id, v) { write_engine(id, 'embeddingDimensions' => v) }),
          model_field('model.gap.model', 'Knowledge gap model (blank = default)', false,
                      ->(id) { Ai::GapSettings.for(id)['model'].to_s }, ->(id, v) { Ai::GapSettings.update!(id, 'model' => v) }),
          model_field('model.deep.model', 'Deep research model (blank = gap analysis model)', false,
                      ->(id) { role_entry(id, 'deep')[:model] }, ->(id, v) { write_role(id, 'deep', 'model' => v) }),
          model_field('model.media.model', 'Media (video/audio) model (blank = default)', false,
                      ->(id) { role_entry(id, 'media')[:model] }, ->(id, v) { write_role(id, 'media', 'model' => v) }),
          model_field('model.suggest.model', 'Reply suggestion model (blank = chat model)', false,
                      ->(id) { role_entry(id, 'suggest')[:model] }, ->(id, v) { write_role(id, 'suggest', 'model' => v) }),
          model_field('model.vision.model', 'Vision (image understanding) model (blank = default)', false,
                      ->(id) { role_entry(id, 'vision')[:model] }, ->(id, v) { write_role(id, 'vision', 'model' => v) }),
          field('model.top_k', 'Models', 'RAG top K (0 = leave as is)', :int, 6, unmanaged_blank: true,
                                                                                 reader: ->(id) { rag_engine(id)['topK'].to_i },
                                                                                 writer: ->(id, v) { v.to_i.zero? || write_engine(id, 'topK' => v) })
        ]
      end

      def role_fields
        Ai::ModelProviders::ROLES.flat_map do |role|
          [
            field("model.#{role}.base_url", 'Models', "#{role.capitalize} base URL (custom/OpenAI-compatible)", :string, '',
                  reader: ->(id) { role_entry(id, role)[:base_url] },
                  writer: ->(id, v) { write_role(id, role, 'base_url' => v) }),
            field("model.#{role}.api_key", 'Models', "#{role.capitalize} API key (blank = leave as is)", :secret, '',
                  unmanaged_blank: true,
                  reader: ->(id) { Ai::ModelProviders.roles(id)[role].to_h['api_key'].to_s },
                  writer: ->(id, v) { write_role(id, role, 'api_key' => v) }),
            field("model.#{role}.provider", 'Models', "#{role.capitalize} provider", :select, 'openrouter', options: PROVIDERS,
                                                                                                            reader: lambda { |id|
                                                                                                              role_entry(id, role)[:provider]
                                                                                                            },
                                                                                                            writer: lambda { |id, v|
                                                                                                              write_role(id, role, 'provider' => v)
                                                                                                            }),
            field("model.#{role}.routing", 'Models', "#{role.capitalize} routing", :select, 'default', options: ROUTING,
                                                                                                       reader: lambda { |id|
                                                                                                         role_entry(id, role)[:routing]
                                                                                                       },
                                                                                                       writer: lambda { |id, v|
                                                                                                         write_role(id, role, 'routing' => v)
                                                                                                       })
          ]
        end
      end

      def model_field(key, label, unmanaged, reader, writer)
        field(key, 'Models', label, :string, '', reader: reader, writer: writer, unmanaged_blank: unmanaged)
      end

      def role_entry(account_id, role)
        Ai::ModelProviders.payload(account_id)[:roles][role]
      end

      def rag_engine(account_id)
        Ai::ModelProviders.payload(account_id)[:engine].to_h.stringify_keys
      end

      # Keeps the role's other values and saved API key; only the given input changes.
      def write_role(account_id, role, changes)
        current = role_entry(account_id, role)
        input = { 'provider' => current[:provider], 'routing' => current[:routing], 'base_url' => current[:base_url] }
        input['model'] = current[:model] if Ai::ModelProviders::MODEL_OVERRIDE_ROLES.include?(role)
        Ai::ModelProviders.update!(account_id, roles: { role => input.merge(changes) })
      end

      def write_engine(account_id, changes)
        Ai::ModelProviders.update!(account_id, engine: changes)
      end

      def action_charge_fields
        group = 'AI action credit charges (0 = free)'
        Ai::ActionCharges::DEFAULTS.keys.map do |action|
          field("action_charge.#{action}", group, Ai::ActionCharges::LABELS.fetch(action), :int, 0,
                reader: ->(id) { Ai::ActionCharges.amount_for(id, action) },
                writer: ->(id, v) { Ai::ActionCharges.update!(id, action => v) })
        end
      end

      def gap_fields
        group = 'Knowledge gap AI'
        bools = { 'fullVerify' => 'Full verify', 'deepResearch' => 'Deep research',
                  'draftTestSkipIntent' => 'Draft tests skip intent',
                  'llmKeywordRuleSimilarity' => 'Use AI to detect similar keyword rules' }
        ints = { 'maxAnalysesPerQuestion' => ['Max analyses per question (0 = unlimited)', 0],
                 'maxFaqTests' => ['Max FAQ tests', 3], 'maxSpokeTests' => ['Max spoke tests', 5],
                 'approveChargeCredits' => ['Credits charged on approve (0 = free)', 0],
                 'autoApproveMinConfidence' => ['Auto approve minimum confidence % (1-100)', 80] }
        bools.map { |key, label| gap_setting(key, group, label, :bool, false) } +
          ints.map { |key, (label, default)| gap_setting(key, group, label, :int, default) }
      end

      def gap_setting(key, group, label, type, default)
        field("gap.#{key}", group, label, type, default,
              reader: ->(id) { Ai::GapSettings.for(id)[key] },
              writer: ->(id, v) { Ai::GapSettings.update!(id, key => v) })
      end

      def toggle_fields
        group = 'Features'
        [
          hub_toggle('spoke_describe_enabled', group, 'Spoke "Generate with AI" enabled', true, Ai::SpokeDescribeFeature::ENABLED),
          hub_toggle('reply_suggestion_enabled', group, 'AI reply suggestion enabled', true, Ai::ReplySuggestionFeature::ENABLED),
          hub_toggle('gap_auto_approve_enabled', group, 'Knowledge gap auto approve enabled', false, Ai::GapFeature::AUTO_APPROVE),
          hub_toggle('gap_fix_enabled', group, 'Knowledge gap fix enabled', true, Ai::GapFeature::FIX),
          hub_toggle('gap_auto_fix_enabled', group, 'Knowledge gap auto fix enabled', true, Ai::GapFeature::AUTO_FIX),
          hub_toggle('pii_guard_enabled', group, 'PII guard enabled', false, Ai::PiiSettings::FEATURE_NAME),
          hub_toggle('cache_enabled', group, 'Answer cache enabled', true, 'cacheEnabled'),
          field('cache_expiry_hours', group, 'Answer cache expiry (hours)', :int, Ai::CacheSettings::DEFAULT_EXPIRY_HOURS,
                reader: ->(id) { hub_value(id, 'cacheExpiryHours', Ai::CacheSettings::DEFAULT_EXPIRY_HOURS) },
                writer: ->(id, v) { Ai::CacheSettings.new(id).update!(expiry_hours: v) }),
          field('ai_only_mode', group, 'AI only mode (never hand over to a human)', :bool, false,
                reader: ->(id) { Ai::HandoffSettings.ai_only?(id) },
                writer: ->(id, v) { Ai::HandoffSettings.update!(id, v) })
        ]
      end

      def human_takeover_fields
        group = 'Temporary human handoff (Personal WhatsApp)'
        {
          'enabled' => ['Pause the AI after a human reply', :bool],
          'minutes' => ['Pause period (minutes, 1-1440)', :int],
          'keyword' => ['Resume keyword', :string],
          'auto_return' => ['Move an open conversation back to Pending after the quiet period', :bool]
        }.map do |name, (label, type)|
          field("human_takeover_#{name}", group, label, type, Ai::HumanTakeover::DEFAULTS[name],
                reader: ->(id) { Ai::HumanTakeover.defaults(id)[name] },
                writer: ->(id, v) { Ai::HumanTakeover.update!(id, name => v) })
        end
      end

      def hub_toggle(key, group, label, default, name)
        field(key, group, label, :bool, default,
              reader: ->(id) { hub_value(id, name, default) },
              writer: ->(id, v) { write_hub(id, name, v) })
      end

      def hub_value(account_id, name, default)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: name, is_active: true)
        return default unless row

        (row.value.presence || row.default_value).to_h.fetch('value', default)
      end

      def write_hub(account_id, name, value)
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: name)
        config = { 'name' => name, 'type' => 'setting', 'value' => value }
        row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      end
    end
  end
end
