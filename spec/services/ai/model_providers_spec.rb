require 'rails_helper'

RSpec.describe Ai::ModelProviders do
  let(:account) { create(:account) }
  let(:openai_roles) { { 'embedding' => { 'provider' => 'openai', 'api_key' => 'sk-secret' } } }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'engine' => 'ai_tools', 'embeddingModel' => 'openai/text-embedding-3-small',
                                          'chatModel' => 'openai/gpt-4o-mini', 'topK' => 4 })
  end

  it 'defaults every role to OpenRouter and never returns keys' do
    described_class.update!(account.id, roles: openai_roles)
    payload = described_class.payload(account.id)

    expect(payload[:roles]['chat']).to include(provider: 'openrouter', routing: 'default', has_key: false)
    expect(payload[:roles]['embedding']).to include(provider: 'openai', has_key: true)
    expect(payload.to_json).not_to include('sk-secret')
  end

  it 'offers an API reranker role that defaults to cohere/rerank-5-fast and accepts a model override' do
    expect(described_class.payload(account.id)[:roles]['rerank']).to include(model: '', default_model: 'cohere/rerank-5-fast')

    described_class.update!(account.id, roles: { 'rerank' => { 'provider' => 'openrouter', 'model' => 'cohere/rerank-5-pro' } })

    expect(described_class.payload(account.id)[:roles]['rerank'][:model]).to eq('cohere/rerank-5-pro')
  end

  it 'exposes a vision role whose model is used by RAG image understanding' do
    expect(described_class.payload(account.id)[:roles]['vision']).to include(
      model: '', default_model: Ai::RagImageSettings::DEFAULT_MODEL
    )

    described_class.update!(account.id, roles: { 'vision' => { 'provider' => 'openrouter', 'model' => 'anthropic/claude-haiku-5.5' } })

    expect(described_class.payload(account.id)[:roles]['vision'][:model]).to eq('anthropic/claude-haiku-5.5')
    expect(Ai::RagImageSettings.model_for(account.id)).to eq('anthropic/claude-haiku-5.5')
  end

  it 'keeps the saved key when none is sent and removes it on request' do
    described_class.update!(account.id, roles: openai_roles)
    described_class.update!(account.id, roles: { 'embedding' => { 'provider' => 'openai', 'base_url' => '' } })
    expect(described_class.roles(account.id).dig('embedding', 'api_key')).to eq('sk-secret')

    expect do
      described_class.update!(account.id, roles: { 'embedding' => { 'provider' => 'openai', 'clear_key' => true } })
    end.to raise_error(described_class::InvalidError, /API key is required/)
  end

  it 'validates provider, routing and topK' do
    expect { described_class.update!(account.id, roles: { 'chat' => { 'provider' => 'x' } }) }
      .to raise_error(described_class::InvalidError, /provider/)
    expect { described_class.update!(account.id, roles: { 'chat' => { 'routing' => 'fast' } }) }
      .to raise_error(described_class::InvalidError, /routing/)
    expect { described_class.update!(account.id, engine: { 'topK' => 0 }) }
      .to raise_error(described_class::InvalidError, /topK/)
  end

  it 'only keeps routing for OpenRouter and flags embedding changes' do
    result = described_class.update!(account.id, roles: { 'chat' => { 'provider' => 'openrouter', 'routing' => 'floor' } })
    expect(result[:roles]['chat'][:routing]).to eq('floor')
    expect(result[:embedding_changed]).to be(false)

    result = described_class.update!(account.id, engine: { 'embeddingModel' => 'openai/text-embedding-3-large' })
    expect(result[:embedding_changed]).to be(true)
  end

  it 'flags indexing changes to the contextual retrieval model' do
    row = AiToolsHubConfig.find_by!(account: account, config_type: 'rag_engine', name: 'rag_engine')
    row.update!(default_value: row.default_value.merge('contextualRetrievalEnabled' => true))

    result = described_class.update!(account.id, roles: { 'contextual' => { 'model' => 'google/gemini-2.5-flash-lite' } })

    expect(result).to include(embedding_changed: false, reindex_required: true)
  end

  it 'is hidden from the loaded hub settings' do
    AiToolsTenantRoute.create!(account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid, bot_api_token: 'b',
                           agent_api_token: 'a', chatwoot_base_url: 'http://chatwoot:3000', is_active: true)
    described_class.update!(account.id, roles: openai_roles)
    cfg = Ai::HubConfig.load(account.id)

    expect(cfg[:settings]).not_to have_key(described_class::NAME)
    expect(cfg[:model_providers]['embedding']['api_key']).to eq('sk-secret')
  end

  it 'stores the intent model override and saves the gap model in the gap settings' do
    result = described_class.update!(account.id, roles: { 'intent' => { 'model' => ' x/intent ' }, 'gap' => { 'model' => 'x/gap' },
                                                          'chat' => { 'model' => 'ignored' } })
    expect(result[:roles]['intent'][:model]).to eq('x/intent')
    expect(result[:roles]['gap'][:model]).to eq('x/gap')
    expect(Ai::GapSettings.for(account.id)['model']).to eq('x/gap')
    expect(described_class.roles(account.id)['chat']).not_to have_key('model')
  end

  it 'exposes a deep research role and saves its model in the deep model role' do
    expect(described_class.payload(account.id)[:roles]['deep']).to include(
      model: '', default_model: 'openai/gpt-4o-mini'
    )

    described_class.update!(account.id, roles: { 'deep' => { 'provider' => 'openrouter', 'model' => 'x/deep' } })

    expect(described_class.payload(account.id)[:roles]['deep'][:model]).to eq('x/deep')
    expect(described_class.roles(account.id).dig('deep', 'model')).to eq('x/deep')
    expect(Ai::GapSettings.for(account.id)['deepModel']).to eq('')
  end

  it 'exposes a media role with a multimodal default model' do
    expect(described_class.payload(account.id)[:roles]['media']).to include(
      model: '', default_model: Ai::RagMediaSettings::DEFAULT_MODEL
    )
  end

  it 'falls back to the legacy gap deep model until the deep role has its own model' do
    Ai::GapSettings.update!(account.id, 'deepModel' => 'legacy/deep')

    expect(described_class.payload(account.id)[:roles]['deep'][:model]).to eq('legacy/deep')

    described_class.update!(account.id, roles: { 'deep' => { 'model' => 'new/deep' } })

    expect(described_class.roles(account.id).dig('deep', 'model')).to eq('new/deep')
    expect(Ai::GapSettings.for(account.id)['deepModel']).to eq('')
  end
end
