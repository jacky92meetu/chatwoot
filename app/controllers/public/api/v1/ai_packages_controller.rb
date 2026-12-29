class Public::Api::V1::AiPackagesController < PublicController
  LIMIT_KEYS = %w[spokes rag_sources rag_pages keyword_rules ai_replies_month].freeze

  def index
    packages = AiToolsAiPackage.ordered.map do |pkg|
      { name: pkg.name, slug: pkg.slug, price: pkg.price.to_f, currency: SystemCurrency.code, limits: pkg.values.slice(*LIMIT_KEYS) }
    end
    render json: { payload: packages }
  end
end
