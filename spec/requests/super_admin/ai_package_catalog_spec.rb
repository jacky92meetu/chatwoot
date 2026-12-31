require 'rails_helper'

RSpec.describe 'Super Admin AI package catalog', type: :request do
  let!(:super_admin) { create(:super_admin) }
  let!(:account) { create(:account) }
  let(:starter) { AiTools::PackageCatalog.packages.find { |p| p.slug == 'growth' } }

  before do
    allow(Whatsapp::EvolutionClient).to receive(:configured?).and_return(false)
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                             default_value: { 'embeddingModel' => 'openai/text-embedding-3-small', 'chatModel' => 'm', 'topK' => 6 })
    sign_in(super_admin, scope: :super_admin)
  end

  it 'seeds Growth, Pro and Accuracy Plus and renders the dashboard' do
    get '/super_admin/ai_package_catalog'

    expect(response).to have_http_status(:success)
    expect(AiToolsAiPackage.pluck(:slug)).to contain_exactly('growth', 'pro', 'accuracy_plus')
    expect(response.body).to include('Growth', 'Pro', 'Playground runs / day', 'Keyword rules / tool routing')
    expect(response.body).to include('RAG settings', 'Upload: max local file size (KB)',
                                     'Re-index: automatic schedule', 'Image: reading enabled',
                                     'Deep research (knowledge gap)')
    expect(response.body).not_to include('RAG image understanding', '>RAG re-index<')
  end

  it 'seeds Accuracy Plus without changing the existing package settings' do
    accuracy_plus = AiTools::PackageCatalog.packages.find { |package| package.slug == 'accuracy_plus' }

    expect(accuracy_plus.name).to eq('Accuracy Plus')
    expect(accuracy_plus.values).to include(
      'model.chat.model' => 'anthropic/claude-haiku-5.5',
      'model.contextual.model' => 'openai/gpt-6-luna',
      'model.embedding.model' => 'qwen/qwen3-embedding-8b',
      'model.embedding.dimensions' => 1024,
      'rag_contextual_retrieval_enabled' => true,
      'rag_fusion_mode' => 'rrf',
      'rag_chunk_strategy' => 'structured',
      'rag_answer_strictness' => 'cited'
    )
    expect(accuracy_plus.values).to include(
      'model.intent.model' => 'deepseek/deepseek-v4.1-flash-1017',
      'model.rerank.model' => 'cohere/rerank-5-fast',
      'model.gap.model' => 'anthropic/claude-haiku-5.5',
      'model.suggest.model' => 'anthropic/claude-haiku-5.5'
    )
    expect(accuracy_plus.values.slice(*Ai::ModelProviders::ROLES.map { |role| "model.#{role}.routing" }))
      .to include('model.intent.routing' => 'floor', 'model.embedding.routing' => 'floor',
                  'model.vision.routing' => 'floor', 'model.deep.routing' => 'flex',
                  'model.contextual.routing' => 'flex', 'model.media.routing' => 'flex')
    expect(AiToolsAiPackage.find_by!(slug: 'growth').values['model.chat.model']).to eq('')
    expect(AiToolsAiPackage.find_by!(slug: 'pro').values['model.chat.model']).to eq('')
  end

  it 'renders the RAG evaluation run report' do
    AiTools::PackageCatalog.packages
    AiToolsRagEvalRun.create!(
      account: account, package_slug: 'accuracy_plus', status: 'completed',
      metrics: { 'case_count' => 4, 'hit_at_k' => 0.75, 'mrr' => 0.625, 'answer_pass_rate' => 0.5 },
      started_at: Time.current, finished_at: Time.current
    )

    get '/super_admin/ai_packages/rag_eval_report'

    expect(response).to have_http_status(:success)
    expect(response.body).to include('RAG Evaluation Report', 'Accuracy Plus', '75.0%', '0.625', '50.0%')
  end

  it 'applies Accuracy Plus embedding settings and flags re-indexing' do
    AiToolsHubConfig.find_by!(account: account, config_type: 'rag_engine').update!(
      default_value: { 'embeddingModel' => 'openai/text-embedding-3-small', 'chatModel' => 'existing/chat', 'topK' => 6 }
    )
    package = AiTools::PackageCatalog.packages.find { |item| item.slug == 'accuracy_plus' }

    result = AiTools::PackageCatalog.apply!(package, account.id)

    expect(result).to have_attributes(errors: [], reindex_required: true)
    expect(Ai::ModelProviders.payload(account.id)[:engine]).to include(
      'embeddingModel' => 'qwen/qwen3-embedding-8b',
      'embeddingDimensions' => 1024
    )
    expect(AiTools::PackageCatalog.label_for(account.id)).to eq('Accuracy Plus')
    expect(Ai::CostPackageMapping.calculator_params(package)).to include(
      'contextual_model' => 'openai/gpt-6-luna',
      'rag_contextual_enabled' => 1
    )
  end

  it 'lists packages in a table with dialogs' do
    get '/super_admin/ai_package_catalog'

    expect(response.body).to include('data-package-dialog="package-dialog-', 'id="package-dialog-', 'id="new-package-dialog"', 'New package')
  end

  it 'adds new packages last and reorders them for the website' do
    starter
    post '/super_admin/ai_package_catalog', params: { name: 'Basic', price: '5' }
    expect(AiTools::PackageCatalog.packages.map(&:slug)).to eq(%w[growth pro accuracy_plus basic])

    pro = AiToolsAiPackage.find_by!(slug: 'pro')
    post "/super_admin/ai_package_catalog/#{pro.id}/move", params: { direction: 'up' }
    post "/super_admin/ai_package_catalog/#{pro.id}/move", params: { direction: 'up' }

    get '/public/api/v1/ai_packages'
    expect(response.parsed_body['payload'].pluck('name')).to eq(['Pro', 'Growth', 'Accuracy Plus', 'Basic'])
  end

  it 'creates a package from defaults or by copying an existing package' do
    post '/super_admin/ai_package_catalog', params: { name: 'Basic', price: '5', copy_from_package_id: '' }
    basic = AiToolsAiPackage.find_by!(name: 'Basic')
    expect(basic).to have_attributes(slug: 'basic', price: 5)
    expect(basic.values['spokes']).to eq(Ai::PackageSettings.defaults['spokes'])

    post '/super_admin/ai_package_catalog/', params: { name: 'Basic Copy', price: '9', copy_from_package_id: starter.id }
    copy = AiToolsAiPackage.find_by!(name: 'Basic Copy')
    expect(copy.values).to eq(starter.values)
    expect(response).to redirect_to(%r{/super_admin/ai_package_catalog})
  end

  it 'regenerates the slug when a package is renamed' do
    patch "/super_admin/ai_package_catalog/#{starter.id}", params: { name: 'Growth', sync: '0', settings: { 'spokes' => '3' } }

    expect(starter.reload).to have_attributes(name: 'Growth', slug: 'growth')
  end

  it 'deletes unused packages but refuses to delete a package in use' do
    package = AiToolsAiPackage.create!(name: 'Temp', slug: 'temp', settings: {})

    delete "/super_admin/ai_package_catalog/#{package.id}"
    expect(AiToolsAiPackage.exists?(package.id)).to be(false)

    AiTools::PackageCatalog.apply!(starter, account.id)
    delete "/super_admin/ai_package_catalog/#{starter.id}"
    expect(AiToolsAiPackage.exists?(starter.id)).to be(true)
    expect(flash[:alert]).to include('still used by accounts')
  end

  it 'reads a legacy deep research package setting through the new model role key' do
    starter.update!(settings: starter.settings.merge('model.gap.deep_model' => 'legacy/deep'))

    expect(starter.reload.values['model.deep.model']).to eq('legacy/deep')
  end

  it 'applies a package and shows its name until a field drifts, then Customize' do
    AiTools::PackageCatalog.apply!(starter, account.id)

    expect(AiTools::Limits.limit_for(account.id, 'spokes')).to eq(3)
    expect(Ai::PlaygroundLimit.max_per_day(account.id)).to eq(0)
    expect(AiTools::PackageCatalog.label_for(account.id)).to eq('Growth')

    Ai::PlaygroundLimit.update!(account.id, 25)
    expect(AiTools::PackageCatalog.label_for(account.id)).to eq('Customize')
    expect(AiTools::PackageCatalog.diff(starter, account.id).map { |field, *| field.key }).to eq(['playground_max_per_day'])
  end

  it 'requires a manual re-index instead of starting one when package sync changes embeddings' do
    AiToolsHubConfig.find_by!(account: account, config_type: 'rag_engine')
                    .update!(default_value: { 'embeddingModel' => 'old/embed', 'chatModel' => 'm', 'topK' => 4 })
    AiTools::PackageCatalog.assign!(starter, account.id)
    starter.update!(settings: starter.settings.merge('model.embedding.model' => 'new/embed'))
    expect(AiTools::RagIndexer).not_to receive(:new)
    expect(Ai::RagIndexJob).not_to receive(:perform_later)

    post "/super_admin/ai_package_catalog/#{starter.id}/sync"

    expect(response).to redirect_to(%r{/super_admin/ai_package_catalog})
    expect(flash[:notice]).to include('Manual RAG Re-index required')
    expect(Ai::ModelProviders.payload(account.id)[:engine]['embeddingModel']).to eq('new/embed')
    expect(AiToolsRagRun.where(account_id: account.id)).to be_empty
  end

  it 'saves package fields and syncs the accounts using it when asked' do
    AiTools::PackageCatalog.apply!(starter, account.id)

    patch "/super_admin/ai_package_catalog/#{starter.id}",
          params: { name: 'Starter', sync: '1', settings: { 'spokes' => '4', 'playground_max_per_day' => '7', 'reindex_schedule' => 'bogus' } }

    expect(response).to redirect_to(%r{/super_admin/ai_package_catalog})
    expect(starter.reload.settings).to include('spokes' => 4, 'playground_max_per_day' => 7, 'reindex_schedule' => 'off')
    expect(AiTools::Limits.limit_for(account.id, 'spokes')).to eq(4)
    expect(Ai::PlaygroundLimit.max_per_day(account.id)).to eq(7)
    expect(AiTools::PackageCatalog.label_for(account.id)).to eq('Starter')
  end

  it 'syncs account agent and inbox limits from package settings' do
    AiTools::PackageCatalog.apply!(starter, account.id)

    patch "/super_admin/ai_package_catalog/#{starter.id}",
          params: { name: 'Starter', sync: '1', settings: { 'account_agents_limit' => '3', 'account_inboxes_limit' => '2' } }

    expect(response).to redirect_to(%r{/super_admin/ai_package_catalog})
    expect(starter.reload.settings).to include('account_agents_limit' => 3, 'account_inboxes_limit' => 2)
    expect(account.reload.limits).to include('agents' => 3, 'inboxes' => 2)
  end

  it 'leaves accounts as Customize when saved without syncing, then syncs manually' do
    AiTools::PackageCatalog.apply!(starter, account.id)

    patch "/super_admin/ai_package_catalog/#{starter.id}", params: { sync: '0', settings: { 'spokes' => '9' } }
    expect(AiTools::PackageCatalog.label_for(account.id)).to eq('Customize')

    post "/super_admin/ai_package_catalog/#{starter.id}/sync"
    expect(AiTools::PackageCatalog.label_for(account.id)).to eq('Starter')
  end

  it 'assigns, applies from the AI Management list and unassigns' do
    post "/super_admin/ai_package_catalog/#{starter.id}/assign", params: { account_ids: [account.id] }
    expect(AiTools::PackageCatalog.package_for(account.id)).to eq(starter)

    post "/super_admin/ai_package_catalog/#{starter.id}/unassign", params: { account_id: account.id }
    expect(AiTools::PackageCatalog.package_for(account.id)).to be_nil

    post '/super_admin/ai_package_catalog/apply', params: { account_id: account.id, package_id: starter.id }
    expect(AiTools::PackageCatalog.label_for(account.id)).to eq('Starter')
  end

  it 'writes model provider and gap settings without touching the saved API key' do
    Ai::ModelProviders.update!(account.id, roles: { 'chat' => { 'provider' => 'openrouter', 'api_key' => 'secret' } })
    Ai::PackageSettings.write(account.id, 'model.chat.routing', 'floor')
    Ai::PackageSettings.write(account.id, 'model.gap.model', 'openai/gpt-4o-mini')

    expect(Ai::ModelProviders.roles(account.id).dig('chat', 'api_key')).to eq('secret')
    expect(Ai::PackageSettings.read(account.id, 'model.gap.model')).to eq('openai/gpt-4o-mini')
  end

  it 'manages the per-role API key and base URL in a package, keeps the stored key on blank, and never shows it' do
    Ai::ModelProviders.update!(account.id, roles: { 'chat' => { 'provider' => 'openrouter', 'api_key' => 'old-key' } })
    starter.update!(settings: starter.values.merge('model.chat.api_key' => 'pkg-key', 'model.chat.provider' => 'openai'))
    AiTools::PackageCatalog.apply!(starter, account.id)

    expect(Ai::ModelProviders.roles(account.id).dig('chat', 'api_key')).to eq('pkg-key')
    expect(Ai::ModelProviders.roles(account.id).dig('chat', 'provider')).to eq('openai')

    patch "/super_admin/ai_package_catalog/#{starter.id}", params: { name: 'Starter', settings: { 'model.chat.api_key' => '' } }
    expect(starter.reload.values['model.chat.api_key']).to eq('pkg-key')

    get '/super_admin/ai_package_catalog'
    expect(response.body).not_to include('pkg-key')
    expect(response.body).to include('Answer (chat)', 'API key')
  end

  describe 'cost calculator integration' do
    before { allow(Ai::ModelPricing).to receive(:catalog).and_return('vendor/chat' => { 'input' => 0.2, 'output' => 0.8 }) }

    it 'loads a package into the calculator' do
      starter.update!(price: 9, settings: starter.values.merge('ai_replies_month' => 777, 'model.chat.model' => 'vendor/chat'))

      get '/super_admin/ai_packages/cost_calculator', params: { package_id: starter.id, load: '1', calc: { package_size: '5' } }

      expect(response.body).to include('value="777"', 'value="vendor/chat"', 'Save to package', 'Calculation details (formulas)')
    end

    it 'keeps submitted calculator inputs not provided by the package when loading a package' do
      get '/super_admin/ai_packages/cost_calculator',
          params: { package_id: starter.id, load: '1',
                    calc: { input_tokens: '4321', output_tokens: '321', cache_hit_pct: '25' } }

      expect(response.body).to include('value="4321"', 'value="321"', 'value="25"')
    end

    it 'saves calculator values, models, price and package settings to a package without syncing accounts' do
      expect(AiTools::PackageCatalog).not_to receive(:sync!)

      post '/super_admin/ai_packages/save_cost_to_package',
           params: { package_id: starter.id, calc: { package_size: '1234', price: '12.5', chat_model: 'vendor/chat', playground_daily: '4' },
                     pkg: { 'cache_expiry_hours' => '48', 'spokes' => '9' } }

      starter.reload
      expect(response).to redirect_to(%r{/cost_calculator})
      expect(starter.price).to eq(12.5)
      expect(starter.values).to include('ai_replies_month' => 1234, 'playground_max_per_day' => 4, 'model.chat.model' => 'vendor/chat',
                                        'cache_expiry_hours' => 48, 'spokes' => 9)
    end

    it 'keeps the package model when the calculator model is blank' do
      starter.update!(settings: starter.values.merge('model.chat.model' => 'keep/me'))

      post '/super_admin/ai_packages/save_cost_to_package', params: { package_id: starter.id, calc: { package_size: '10' } }

      expect(starter.reload.values['model.chat.model']).to eq('keep/me')
    end
  end
end
