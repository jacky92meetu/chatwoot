require 'rails_helper'

RSpec.describe Ai::PackageSettings do
  let(:account) { create(:account) }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'engine' => 'ai_tools', 'embeddingModel' => 'openai/text-embedding-3-small',
                                           'chatModel' => 'openai/gpt-4o-mini', 'topK' => 4 })
  end

  it 'exposes the combined RAG settings fields' do
    expect(described_class.fields.keys).to include(
      'image_enabled', 'image_mode', 'image_include_alt_text', 'image_max_images_per_page',
      'image_max_image_bytes', 'image_min_image_bytes', 'image_prompt',
      'reindex_cooldown_minutes', 'reindex_schedule', 'reindex_max_runs_per_day',
      'rag_upload.max_file_bytes', 'rag_upload.max_text_bytes',
      'media_video_enabled', 'media_audio_enabled', 'media_max_media_per_page',
      'media_max_media_bytes', 'media_prompt', 'rag_contextual_retrieval_enabled',
      'rag_fusion_mode', 'rag_rrf_k', 'rag_chunk_strategy', 'rag_answer_strictness',
      'model.contextual.model', 'model.embedding.dimensions'
    )
    expect(described_class.groups.keys).to include('RAG settings')
    expect(described_class.groups.keys).not_to include('RAG image understanding', 'RAG re-index')
  end

  it 'defaults new package routing fields to flex' do
    routing_defaults = described_class.defaults.slice(*Ai::ModelProviders::ROLES.map { |role| "model.#{role}.routing" })

    expect(routing_defaults.values.uniq).to eq(['flex'])
  end

  it 'writes Accuracy Plus controls through the RAG and contextual-model settings' do
    described_class.write(account.id, 'rag_contextual_retrieval_enabled', true)
    described_class.write(account.id, 'rag_fusion_mode', 'rrf')
    described_class.write(account.id, 'rag_chunk_strategy', 'structured')
    described_class.write(account.id, 'rag_answer_strictness', 'cited')
    described_class.write(account.id, 'model.contextual.model', 'openai/gpt-6-luna')
    described_class.write(account.id, 'model.embedding.dimensions', 1024)

    expect(Ai::RagRetrievalSettings.for(account.id)).to include(
      'contextualRetrievalEnabled' => true,
      'fusionMode' => 'rrf',
      'chunkStrategy' => 'structured',
      'answerStrictness' => 'cited'
    )
    expect(Ai::ModelProviders.roles(account.id).dig('contextual', 'model')).to eq('openai/gpt-6-luna')
    expect(Ai::ModelProviders.payload(account.id)[:engine]['embeddingDimensions']).to eq(1024)
  end

  it 'groups the deep research model under its own Models section' do
    sections = described_class.model_sections(described_class.groups.fetch('Models')).to_h

    deep_keys = sections.fetch('Deep research (knowledge gap)').map { |field, _label| field.key }
    gap_keys = sections.fetch('Knowledge gap analysis').map { |field, _label| field.key }

    expect(deep_keys).to include('model.deep.model')
    expect(gap_keys).not_to include('model.deep.model')
  end

  it 'reads and writes the deep research model through the deep model role' do
    expect(described_class.read(account.id, 'model.deep.model')).to eq('')

    described_class.write(account.id, 'model.deep.model', 'x/deep')

    expect(described_class.read(account.id, 'model.deep.model')).to eq('x/deep')
    expect(Ai::ModelProviders.roles(account.id).dig('deep', 'model')).to eq('x/deep')
  end

  it 'reads and writes RAG image settings through the shared service' do
    expect(described_class.read(account.id, 'image_enabled')).to be(true)
    expect(described_class.read(account.id, 'image_mode')).to eq('vision')

    described_class.write(account.id, 'image_enabled', false)
    described_class.write(account.id, 'image_mode', 'alt')
    described_class.write(account.id, 'image_max_images_per_page', 3)

    expect(Ai::RagImageSettings.settings_for(account.id)).to include(
      'enabled' => false, 'mode' => 'alt', 'max_images_per_page' => 3
    )
  end

  it 'reads and writes RAG local upload limits through the shared service' do
    expect(described_class.read(account.id, 'rag_upload.max_file_bytes')).to eq(10.megabytes)

    described_class.write(account.id, 'rag_upload.max_file_bytes', 5.megabytes)
    described_class.write(account.id, 'rag_upload.max_text_bytes', 1.megabyte)

    expect(Ai::RagUploadSettings.settings_for(account.id)).to eq(
      'max_file_bytes' => 5.megabytes, 'max_text_bytes' => 1.megabyte
    )
  end

  it 'exposes AI replies per month in the package limits' do
    expect(described_class.fields['ai_replies_month'].group).to eq('Package limits (0 = unlimited)')
  end

  it 'exposes the AI keyword rules limit with a default of 100' do
    expect(described_class.fields['keyword_rules']).to have_attributes(group: 'Package limits (0 = unlimited)', default: 100)
    expect(described_class.read(account.id, 'keyword_rules')).to eq(100)
  end

  it 'displays byte settings in KB and converts submitted KB back to bytes' do
    field = described_class.fields['rag_upload.max_file_bytes']

    expect(field.unit).to eq('KB')
    expect(described_class.to_display(field, 10.megabytes)).to eq(10_240)
    expect(described_class.from_display(field, 10_240)).to eq(10.megabytes)
    expect(described_class.display(field, 10.megabytes)).to eq('10240 KB')
  end

  it 'exposes the account limit fields' do
    expect(described_class.fields.keys).to include(
      'account_agents_limit', 'account_inboxes_limit'
    )
  end

  it 'writes positive account limits and preserves other limits' do
    account.update!(limits: { 'agents' => 5, 'inboxes' => 2, 'emails' => 100 })
    expect(described_class.read(account.id, 'account_agents_limit')).to eq(5)
    expect(described_class.read(account.id, 'account_inboxes_limit')).to eq(2)

    described_class.write(account.id, 'account_agents_limit', 12)
    described_class.write(account.id, 'account_inboxes_limit', 4)

    expect(account.reload.limits).to include(
      'agents' => 12, 'inboxes' => 4, 'emails' => 100
    )
  end

  it 'leaves account limits unchanged when the package value is zero' do
    account.update!(limits: { 'agents' => 5, 'inboxes' => 2 })

    described_class.write(account.id, 'account_agents_limit', 0)
    described_class.write(account.id, 'account_inboxes_limit', 0)

    expect(account.reload.limits).to eq('agents' => 5, 'inboxes' => 2)
  end

  it 'manages the temporary human handoff defaults through the package' do
    described_class.write(account.id, 'human_takeover_minutes', 15)
    described_class.write(account.id, 'human_takeover_keyword', '/bot')
    described_class.write(account.id, 'human_takeover_enabled', false)

    expect(described_class.read(account.id, 'human_takeover_minutes')).to eq(15)
    expect(described_class.read(account.id, 'human_takeover_keyword')).to eq('/bot')
    expect(Ai::HumanTakeover.defaults(account.id)).to include('enabled' => false, 'minutes' => 15)
    expect(described_class.groups.keys).to include('Temporary human handoff (Personal WhatsApp)')
  end
end
