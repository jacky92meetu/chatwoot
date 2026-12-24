# Maps the AI Cost Calculator inputs to AI package settings (and back) so both can be managed from one place.
module Ai
  module CostPackageMapping
    NUMBERS = {
      'package_size' => 'ai_replies_month',
      'rag_tokens_per_credit' => 'rag_reindex_tokens_per_credit',
      'playground_daily' => 'playground_max_per_day',
      'spoke_daily' => 'spoke_describe_max_per_day',
      'suggest_daily' => 'reply_suggestion_max_per_day',
      'suggest_credits' => 'action_charge.reply_suggestion',
      'playground_credits' => 'action_charge.playground',
      'spoke_credits' => 'action_charge.spoke_describe',
      'gap_suggest_credits' => 'action_charge.gap_suggest',
      'gap_faq_test_credits' => 'action_charge.gap_faq_test',
      'gap_draft_test_credits' => 'action_charge.gap_draft_test',
      'rag_reindexes' => 'reindex_max_runs_per_day',
      'gap_fixes' => 'gap_max_analyses_per_day',
      'gap_credits' => 'gap.approveChargeCredits',
      'gap_llm_similarity' => 'gap.llmKeywordRuleSimilarity',
      'rag_rerank_enabled' => 'rag_rerank_enabled',
      'rag_rerank_candidates' => 'rag_rerank_candidates',
      'rag_contextual_enabled' => 'rag_contextual_retrieval_enabled'
    }.freeze
    MODELS = {
      'chat_model' => 'model.chat.model',
      'embedding_model' => 'model.embedding.model',
      'contextual_model' => 'model.contextual.model',
      'intent_model' => 'model.intent.model',
      'rerank_model' => 'model.rerank.model',
      'gap_model' => 'model.gap.model',
      'deep_model' => 'model.deep.model',
      'vision_model' => 'model.vision.model',
      'media_model' => 'model.media.model',
      'suggest_model' => 'model.suggest.model'
    }.freeze
    class << self
      # Package settings the calculator already edits through its own inputs (hidden from the Package settings section).
      def calculator_keys
        NUMBERS.values + MODELS.values
      end

      # Calculator form values for a package.
      def calculator_params(package)
        values = package.values
        params = { 'price' => package.price.to_f }
        NUMBERS.each do |calc_key, key|
          value = values[key]
          params[calc_key] = value == true ? 1 : (value == false ? 0 : value)
        end
        MODELS.each { |calc_key, key| params[calc_key] = values[key] }
        params.reject { |_, value| value.nil? || (value.is_a?(String) && value.strip.empty?) }
      end

      # Full settings for a package after pushing calculator values and package-settings edits into it.
      def settings_for(package, calculator, pkg_params)
        fields = Ai::PackageSettings.fields
        settings = package.values.dup
        NUMBERS.each { |calc_key, key| settings[key] = Ai::PackageSettings.cast(fields[key], calculator.inputs[calc_key]) }
        MODELS.each do |calc_key, key|
          settings[key] = calculator.models[calc_key.delete_suffix('_model')] if calculator.models[calc_key.delete_suffix('_model')].present?
        end
        submitted(pkg_params, fields, package).each { |key, value| settings[key] = value }
        settings
      end

      private

      def submitted(pkg_params, fields, package)
        pkg_params.to_h.stringify_keys.slice(*(fields.keys - calculator_keys)).to_h do |key, raw|
          field = fields[key]
          value = Ai::PackageSettings.cast(field, Ai::PackageSettings.from_display(field, raw))
          value = package.values[key] if field.type == :secret && value.blank?
          [key, field.options && field.options.exclude?(value) ? field.default : value]
        end
      end
    end
  end
end
