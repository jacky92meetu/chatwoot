# Superadmin what-if calculator: provider cost of a fully consumed AI package, for cycle and credit mode.
# Cycle mode: the package is a monthly reply limit, so RAG re-index and gap fixes cost extra but use no replies.
# Credit mode: replies, RAG re-index and gap fixes all draw from one credit pool, so they shrink the reply count.
module Ai
  class CostCalculator
    DEFAULTS = {
      'package_size' => 1000, 'price' => 0.0, 'days' => 30,
      'input_tokens' => 3000, 'output_tokens' => 300, 'input_price' => 0.15, 'output_price' => 0.6,
      'cache_hit_pct' => 0.0, 'embedding_cost' => 0.00001,
      'rag_tokens' => 200_000, 'rag_reindexes' => 2, 'rag_tokens_per_credit' => 50_000, 'rag_price' => 0.02,
      'gap_fixes' => 1, 'gap_credits' => 1, 'gap_suggest_credits' => 0,
      'gap_faq_test_credits' => 0, 'gap_faq_tests' => 1, 'gap_draft_test_credits' => 0, 'gap_draft_tests' => 1, 'gap_cost' => 0.002, 'gap_deep_pct' => 0,
      'gap_llm_similarity' => 0, 'gap_similarity_input_tokens' => 600, 'gap_similarity_output_tokens' => 30,
      'playground_daily' => 10, 'playground_credits' => 0, 'playground_cost' => 0.003,
      'spoke_daily' => 10, 'spoke_credits' => 0, 'spoke_cost' => 0.0005, 'spoke_input_tokens' => 1500, 'spoke_output_tokens' => 600,
      'suggest_daily' => 20, 'suggest_credits' => 0, 'suggest_cost' => 0.0008,
      'suggest_input_tokens' => 3500, 'suggest_output_tokens' => 250,
      'intent_input_tokens' => 500, 'intent_output_tokens' => 20,
      'spoke_reply_pct' => 100, 'spoke_reply_input_tokens' => 1000, 'spoke_reply_output_tokens' => 300,
      'gap_input_tokens' => 3000, 'gap_output_tokens' => 500,
      'rerank_pct' => 0, 'rerank_tokens' => 1500, 'rerank_price' => 0.0, 'rerank_request_price' => 0.0,
      'vision_images' => 10, 'vision_input_tokens' => 800, 'vision_output_tokens' => 150
    }.freeze

    MODEL_ROLES = %w[chat embedding intent gap deep rerank vision media suggest].freeze
    RUN_COSTS = %w[gap_cost playground_cost spoke_cost suggest_cost].freeze
    EMBEDDING_QUERY_TOKENS = 500

    attr_reader :inputs, :models, :sources, :derived

    class << self
      # Defaults overridden by what this installation actually spent in the month covered by the report.
      # Real measurements replace the submitted values; fields without real data keep what the user typed.
      # `row` is one account's report row (or the totals); `peak` uses the most expensive run instead of the average.
      def with_real_usage(params, row, peak: false)
        params = (params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h).stringify_keys
        params.merge(per_reply(row)).merge(per_run(row, peak))
      end

      private

      def per_reply(totals)
        return {} unless totals.replies.to_i.positive?

        { 'input_tokens' => (totals.input_tokens.to_f / totals.replies).round,
          'output_tokens' => (totals.output_tokens.to_f / totals.replies).round }.select { |_, v| v.positive? }
      end

      def per_run(totals, peak)
        {}.tap do |h|
          if totals.playground_runs.to_i.positive?
            h['playground_cost'] = (peak ? totals.peak_run_cost : totals.playground_cost.to_f / totals.playground_runs).to_f.round(6)
          end
          if totals.spoke_runs.to_i.positive?
            h['spoke_cost'] = (peak ? totals.spoke_peak_cost : totals.spoke_cost.to_f / totals.spoke_runs).to_f.round(6)
          end
        end
      end
    end

    # `pricing` is Ai::ModelPricing.resolve output; model prices win over typed prices, which win over defaults.
    # Without pricing the calculator only uses the typed numbers and defaults.
    def initialize(params = {}, defaults: DEFAULTS, pricing: {})
      params = (params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h).stringify_keys
      @pricing = pricing.to_h
      @sources = {}
      @derived = {}
      @inputs = defaults.to_h do |key, default|
        raw = params[key]
        [key, raw.to_s.strip.empty? ? default : number(raw, default)]
      end
      @models = MODEL_ROLES.index_with { |role| params["#{role}_model"].to_s.strip }
      @typed_runs = RUN_COSTS.reject { |key| params[key].to_s.strip.empty? }
      apply_model_prices
      apply_run_costs
    end

    # Everything a form/scenario needs to rebuild this calculator: numbers plus the typed model names.
    def form_values
      @inputs.merge(MODEL_ROLES.to_h { |role| ["#{role}_model", @models[role]] })
    end

    def result
      { 'cycle' => cycle, 'credit' => credit }
    end

    # Runs per month for each capped feature (see runs_month).
    def monthly_runs
      { 'rag' => rag_runs_month, 'gap' => gap_fixes_month, 'playground' => playground_runs_month, 'spoke' => spoke_runs_month,
        'suggest' => suggest_runs_month }
    end

    def credits_per_run(cap_key)
      case cap_key
      when 'gap_fixes' then gap_credits_per_fix
      when 'rag_reindexes' then i('rag_tokens') / [i('rag_tokens_per_credit'), 1].max
      when 'playground_daily' then i('playground_credits')
      when 'spoke_daily' then i('spoke_credits')
      when 'suggest_daily' then i('suggest_credits')
      else 0
      end
    end

    # True when a feature's per-day cap is 0 and its runs are bounded by the package credits instead.
    def credit_bounded?(cap_key)
      i(cap_key) <= 0 && credits_per_run(cap_key).positive?
    end

    private

    def apply_model_prices
      price_from('chat', 'input_price' => 'input', 'output_price' => 'output')
      price_from('gap', 'gap_input_price' => 'input', 'gap_output_price' => 'output')
      price_from('intent', 'intent_input_price' => 'input', 'intent_output_price' => 'output')
      price_from('deep', 'deep_input_price' => 'input', 'deep_output_price' => 'output')
      price_from('rerank', 'rerank_price' => 'input', 'rerank_request_price' => 'request')
      price_from('suggest', 'suggest_input_price' => 'input', 'suggest_output_price' => 'output')
      price_from('vision', 'vision_input_price' => 'input', 'vision_output_price' => 'output')
      emb = model_price('embedding')
      return unless emb

      set_price('rag_price', emb['input'], 'embedding')
      set_price('embedding_cost', emb['input'] * EMBEDDING_QUERY_TOKENS / 1_000_000.0, 'embedding')
    end

    # Per-run costs follow the live prices unless the user typed (or real usage measured) a value.
    def apply_run_costs
      derive('gap_cost', 'gap', gap_fix_cost) if @sources.key?('gap_input_price')
      if @sources.key?('input_price')
        reply = tokens_cost('input_tokens', 'output_tokens', 'input_price', 'output_price') + i('embedding_cost') + intent_cost + rerank_cost
        derive('playground_cost', 'chat', reply)
      end
      if @sources.key?('suggest_input_price')
        derive('suggest_cost', 'suggest',
               tokens_cost('suggest_input_tokens', 'suggest_output_tokens', 'suggest_input_price', 'suggest_output_price'))
      end
      return unless @sources.key?('gap_input_price')

      derive('spoke_cost', 'gap', tokens_cost('spoke_input_tokens', 'spoke_output_tokens', 'gap_input_price', 'gap_output_price'))
    end

    def gap_fix_cost
      cost = tokens_cost('gap_input_tokens', 'gap_output_tokens', 'gap_input_price', 'gap_output_price')
      if i('gap_llm_similarity').positive?
        cost += tokens_cost('gap_similarity_input_tokens', 'gap_similarity_output_tokens', 'gap_input_price', 'gap_output_price')
      end
      if @sources.key?('deep_input_price')
        cost += i('gap_deep_pct').clamp(0, 100) / 100.0 * tokens_cost('gap_input_tokens', 'gap_output_tokens', 'deep_input_price', 'deep_output_price')
      end
      cost
    end

    def derive(key, role, value)
      return if @typed_runs.include?(key)

      @inputs[key] = value.round(6)
      @derived[key] = role
    end

    def price_from(role, mapping)
      price = model_price(role)
      mapping.each do |key, side|
        set_price(key, price[side], role) if price
      end
    end

    def model_price(role)
      @pricing.dig(role, :price)
    end

    def set_price(key, value, source)
      @inputs[key] = value.to_f
      @sources[key] = source
    end

    def number(raw, default)
      value = Float(raw.to_s)
      value.negative? ? default : value
    rescue ArgumentError, TypeError
      default
    end

    def i(key)
      @inputs[key]
    end

    def reply_cost_each
      llm = tokens_cost('input_tokens', 'output_tokens', 'input_price', 'output_price')
      (llm * (1 - ([i('cache_hit_pct'), 100].min / 100.0))) + i('embedding_cost') + intent_cost + spoke_reply_cost + rerank_cost
    end

    # Spoke reranking on the share of replies that use it; a model bills either per token or per request.
    def rerank_cost
      i('rerank_pct').clamp(0, 100) / 100.0 * (((i('rerank_tokens') * i('rerank_price')) / 1_000_000.0) + i('rerank_request_price'))
    end

    # Extra chat-model call when a reply runs an API spoke; not reduced by the QA cache.
    def spoke_reply_cost
      i('spoke_reply_pct').clamp(0, 100) / 100.0 *
        tokens_cost('spoke_reply_input_tokens', 'spoke_reply_output_tokens', 'input_price', 'output_price')
    end

    def tokens_cost(input_tokens, output_tokens, input_price, output_price)
      ((i(input_tokens) * i(input_price).to_f) + (i(output_tokens) * i(output_price).to_f)) / 1_000_000.0
    end

    # Intent classification runs on every reply but only costs anything once an intent model price is known.
    def intent_cost
      tokens_cost('intent_input_tokens', 'intent_output_tokens', 'intent_input_price', 'intent_output_price')
    end

    # cap > 0: cap x days. cap = 0 (unlimited): the package credits divided by the credits charged per run,
    # or 0 when runs are free and so nothing bounds them.
    def runs_month(cap_key)
      return i(cap_key) * i('days') if i(cap_key).positive?

      per_run = credits_per_run(cap_key)
      per_run.positive? ? (i('package_size').floor / per_run).floor : 0
    end

    # Approve charge plus the suggest-with-AI charge and the FAQ / draft tests run for each fix.
    def gap_credits_per_fix
      i('gap_credits') + i('gap_suggest_credits') + (i('gap_faq_test_credits') * i('gap_faq_tests')) +
        (i('gap_draft_test_credits') * i('gap_draft_tests'))
    end

    def rag_runs_month
      runs_month('rag_reindexes')
    end

    def playground_runs_month
      runs_month('playground_daily')
    end

    def suggest_runs_month
      runs_month('suggest_daily')
    end

    def spoke_runs_month
      runs_month('spoke_daily')
    end

    def rag_credits
      (i('rag_tokens') * rag_runs_month / [i('rag_tokens_per_credit'), 1].max).ceil
    end

    def rag_cost
      i('rag_tokens') * rag_runs_month * i('rag_price') / 1_000_000.0
    end

    # Vision image understanding runs while re-indexing: images per re-index, per day, per month.
    def vision_cost
      images = i('vision_images') * rag_runs_month
      images * tokens_cost('vision_input_tokens', 'vision_output_tokens', 'vision_input_price', 'vision_output_price')
    end

    def gap_fixes_month
      runs_month('gap_fixes')
    end

    def gap_credits
      (gap_fixes_month * gap_credits_per_fix).ceil
    end

    def gap_cost
      gap_fixes_month * i('gap_cost')
    end

    def playground_cost
      playground_runs_month * i('playground_cost')
    end

    def spoke_cost
      spoke_runs_month * i('spoke_cost')
    end

    def suggest_cost
      suggest_runs_month * i('suggest_cost')
    end

    def cycle
      build(replies: i('package_size'), pool: nil, rag: rag_cost, gap: gap_cost, vision: vision_cost)
    end

    def credit
      pool = i('package_size').floor
      replies = [pool - rag_credits - gap_credits, 0].max
      build(replies: replies, pool: pool, rag: rag_cost, gap: gap_cost, rag_credits: rag_credits,
            gap_credits: gap_credits, vision: vision_cost)
    end

    # Credits are charged per reply, RAG re-index and gap fix; playground and spoke generate are free for the customer.
    def build(replies:, pool:, rag:, gap:, vision:, rag_credits: 0, gap_credits: 0)
      reply = replies * reply_cost_each
      total = reply + rag + gap + vision + playground_cost + spoke_cost + suggest_cost
      price = i('price')
      units = pool || replies
      { 'replies' => replies.to_i, 'credits' => pool, 'rag_credits' => rag_credits, 'gap_credits' => gap_credits,
        'reply_cost' => reply, 'rag_cost' => rag, 'gap_cost' => gap, 'vision_cost' => vision,
        'playground_cost' => playground_cost, 'spoke_cost' => spoke_cost, 'suggest_cost' => suggest_cost, 'total' => total,
        'reply_charge' => share(price, replies, units), 'rag_charge' => share(price, rag_credits, units),
        'gap_charge' => share(price, gap_credits, units),
        'cost_per_unit' => (total / units if units.to_f.positive?),
        'price_per_unit' => (price / units if price.positive? && units.to_f.positive?),
        'margin_per_unit' => ((price / units) - (total / units) if price.positive? && units.to_f.positive?),
        'revenue' => (price if price.positive?), 'margin' => (price - total if price.positive?) }
    end

    def share(price, part, units)
      units.to_f.positive? ? price * part / units : 0.0
    end
  end
end
