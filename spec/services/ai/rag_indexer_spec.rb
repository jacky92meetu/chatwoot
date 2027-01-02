require 'rails_helper'

RSpec.describe Ai::RagIndexer do
  let(:account) { create(:account) }
  let!(:source) do
    AiToolsRagSource.create!(
      account: account, name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end
  let(:run) do
    AiToolsRagRun.create!(
      account: account,
      status: 'running',
      started_at: Time.current
    )
  end
  let(:indexer) { described_class.new(account, run) }

  before do
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    allow(indexer).to receive(:update_progress)
    allow(indexer).to receive(:crawl_sites).and_return([])
    allow(indexer).to receive(:build_page_records).and_return([])
    allow(indexer).to receive(:log_failure)
    allow(indexer).to receive(:post_failure)
  end

  def insert_cached_answer
    Ai::QaCache.connection.execute(
      "INSERT INTO ai_tools_qa_cache (account_id, question_hash, question_text, answer) VALUES (#{account.id}, 'h', 'q', 'a')"
    )
  end

  it 'keeps cached answers when no page changed' do
    insert_cached_answer
    page = { site: 'https://example.com', url: 'https://example.com/page', chunks: ['hello'], content_hash: 'x' }
    allow(indexer).to receive(:crawl_sites).and_return([page])
    allow(indexer).to receive(:build_page_records).and_return([page])
    allow(indexer).to receive(:unchanged_page?).and_return(true)

    indexer.perform

    expect(Ai::QaCache.stats(account.id)[:entries]).to eq(1)
  end

  it 'runs a complete changed-page re-index and meters the embedding tokens' do
    openrouter = instance_double(Ai::OpenRouter)
    allow(indexer).to receive(:embedder).and_return(openrouter)
    vector = [0.1] * 4096
    allow(openrouter).to receive(:embeddings) do |_model, inputs|
      { 'data' => inputs.map { { 'embedding' => vector } },
        'usage' => { 'prompt_tokens' => 100_000 } }
    end
    allow(indexer).to receive(:crawl_sites).and_return(
      [{ site: 'https://example.com', url: 'https://example.com/page', selector: 'main',
         text: ('hello world ' * 100) }]
    )
    allow(indexer).to receive(:build_page_records).and_call_original
    insert_cached_answer

    indexer.perform

    expect(Ai::QaCache.stats(account.id)[:entries]).to eq(0)
    expect(run.reload).to have_attributes(status: 'success', embedding_tokens: 100_000,
                                          embedding_credits_charged: 2)
    expect(AiToolsRagReindexPage.find_by!(run_id: run.id)).to have_attributes(status: 'success')
    expect(AiTools::RagReindexQuota.status(account.id)).to include(tokens_used: 100_000,
                                                               credits_used: 2, pending_tokens: 0)
  ensure
    indexer.send(:connection).execute("DROP TABLE IF EXISTS #{indexer.send(:staging_table)}")
  end

  it 'saves vectors and records actual embedding tokens after the save' do
    task = run.reindex_pages.create!(
      account_id: account.id, hub_config_id: source.id, url: 'https://example.com/page',
      site: 'https://example.com', content_hash: 'hash', chunk_count: 2,
      payload: { 'chunks' => %w[one two] }
    )
    AiTools::RagReindexQuota.ensure_usage_rows!(
      account.id, run, [{ hub_config_id: source.id, source_key: 'https://example.com' }]
    )
    indexer.send(:prepare_staging)
    data = [{ 'embedding' => [0.1] * 4096 }, { 'embedding' => [0.2] * 4096 }]
    response = { 'data' => data, 'usage' => { 'prompt_tokens' => 100_000 } }

    result = indexer.send(:save_embedding_batch, task, %w[one two], data, 0, response)

    expect(result).to include(ok: true, charged: 2)
    expect(task.reload).to have_attributes(chunks_embedded: 2, input_tokens: 100_000)
    expect(run.reload.embedding_tokens).to eq(100_000)
    expect(AiToolsRagReindexUsage.find_by!(run_id: run.id).input_tokens).to eq(100_000)
  ensure
    indexer.send(:connection).execute("DROP TABLE IF EXISTS #{indexer.send(:staging_table)}")
  end

  it 'dual-writes the 1024-dimensional vector and its legacy-compatible 4096 vector' do
    indexer.instance_variable_set(:@rag, { 'embeddingDimensions' => 1024 })
    indexer.send(
      :insert_row,
      { page_content: 'migrated chunk', metadata: { 'source' => '/migrated', 'site' => 'https://example.com' } },
      Array.new(1024, 0.1),
      'ai_tools_docs'
    )

    dimensions = indexer.send(:connection).select_one(
      "SELECT vector_dims(embedding) AS legacy, vector_dims(embedding_1024) AS target " \
      "FROM ai_tools_docs WHERE account_id = #{account.id} AND \"pageContent\" = 'migrated chunk'"
    )

    expect(dimensions).to include('legacy' => 4096, 'target' => 1024)
  ensure
    indexer.send(:connection).execute(
      "DELETE FROM ai_tools_docs WHERE account_id = #{account.id} AND \"pageContent\" = 'migrated chunk'"
    )
  end

  it 'includes the embedding provider endpoint in the page content hash' do
    indexer.instance_variable_set(:@rag, { 'embeddingModel' => 'qwen/embed', 'embeddingDimensions' => 1024 })
    indexer.instance_variable_set(
      :@cfg, { model_providers: { 'embedding' => { 'provider' => 'openrouter', 'base_url' => 'https://one.test' } } }
    )
    original = indexer.send(:content_hash, 'page content', 'qwen/embed', {}, {})
    indexer.instance_variable_set(
      :@cfg, { model_providers: { 'embedding' => { 'provider' => 'openrouter', 'base_url' => 'https://two.test' } } }
    )

    changed = indexer.send(:content_hash, 'page content', 'qwen/embed', {}, {})

    expect(changed).not_to eq(original)
  end

  it 'rejects a resumed migration when the embedding provider changed' do
    old_providers = { 'embedding' => { 'provider' => 'openrouter', 'base_url' => 'https://old.test' } }
    current_providers = { 'embedding' => { 'provider' => 'custom', 'base_url' => 'https://current.test' } }
    rag_settings = { 'embeddingModel' => 'qwen/embed', 'embeddingDimensions' => 1024 }
    indexer.instance_variable_set(:@rag, rag_settings)
    indexer.instance_variable_set(
      :@cfg, indexer.instance_variable_get(:@cfg).merge(model_providers: current_providers)
    )
    run.update!(embedding_migration_digest: Ai::RagEmbeddingIndex.migration_digest(rag_settings, old_providers))

    expect { indexer.send(:verify_migration_digest!) }
      .to raise_error(RuntimeError, /Embedding settings changed/)
    expect(run.reload.status).to eq('failed')
    expect(run.error).to include('Embedding settings changed')
  end

  it 'keeps local file pages and docs during a website re-index' do
    AiToolsRagSource.create!(
      account: account, name: 'petopia', is_active: true,
      default_value: { 'type' => 'rag_site', 'source_type' => 'file',
                       'source_key' => 'file://petopia', 'enabled' => true }
    )
    conn = AiToolsRagRun.connection
    vector = "[#{Array.new(4096, 0.1).join(',')}]"
    conn.execute(
      'INSERT INTO ai_tools_rag_pages (account_id, url, site, content_hash, chunk_count) ' \
      "VALUES (#{account.id}, 'file://petopia#page=1', 'file://petopia#page=1', 'filehash', 1)"
    )
    conn.execute(
      %(INSERT INTO ai_tools_docs (account_id, "pageContent", metadata, embedding) VALUES ) +
      %((#{account.id}, 'local file text', '{"source":"file://petopia#page=1","site":"file://petopia#page=1"}'::jsonb, '#{vector}'::vector))
    )
    indexer.instance_variable_set(:@rag, { 'embeddingDimensions' => 1024, 'embeddingModel' => 'qwen/qwen3-embedding-8b' })
    openrouter = instance_double(Ai::OpenRouter)
    allow(indexer).to receive(:embedder).and_return(openrouter)
    allow(openrouter).to receive(:embeddings) do |_model, inputs, dimensions: nil|
      { 'data' => inputs.map { { 'embedding' => [0.1] * (dimensions || 4096) } }, 'usage' => { 'prompt_tokens' => 10 } }
    end

    allow(indexer).to receive(:crawl_sites).and_return(
      [{ site: 'https://example.com', url: 'https://example.com/page', selector: 'main', text: ('hello world ' * 100) }]
    )
    allow(indexer).to receive(:build_page_records).and_call_original

    indexer.perform

    expect(run.reload.removed_urls).to eq([])
    expect(conn.select_values("SELECT url FROM ai_tools_rag_pages WHERE account_id = #{account.id} ORDER BY url"))
      .to eq(['file://petopia#page=1', 'https://example.com/page'])
    expect(conn.select_values("SELECT metadata->>'site' FROM ai_tools_docs WHERE account_id = #{account.id} ORDER BY 1"))
      .to include('file://petopia#page=1', 'https://example.com')
    expect(conn.select_value(
      "SELECT vector_dims(embedding_1024) FROM ai_tools_docs " \
      "WHERE account_id = #{account.id} AND metadata->>'source' = 'file://petopia#page=1'"
    )).to eq(1024)
    expect(Ai::RagEmbeddingIndex.migrated?(
      account.id, rag_settings: { 'embeddingDimensions' => 1024, 'embeddingModel' => 'qwen/qwen3-embedding-8b' },
      model_providers: indexer.instance_variable_get(:@cfg)[:model_providers]
    )).to be(true)
  ensure
    AiToolsRagRun.connection.execute("DROP TABLE IF EXISTS #{indexer.send(:staging_table)}")
  end

  it 'migrates a file-only index without requiring crawlable web sources' do
    old_providers = { 'embedding' => { 'provider' => 'openrouter', 'base_url' => 'https://old.test' } }
    current_providers = { 'embedding' => { 'provider' => 'custom', 'base_url' => 'https://current.test' } }
    file_source = AiToolsRagSource.create!(
      account: account, name: 'file_only', is_active: true,
      default_value: { 'type' => 'rag_site', 'source_type' => 'file',
                       'source_key' => 'file://only', 'enabled' => true }
    )
    AiToolsRagEmbeddingState.create!(
      account: account, status: 'migrated', embedding_model: 'qwen/embed', dimensions: 1024,
      embedding_provider_digest: Ai::RagEmbeddingIndex.provider_digest(old_providers), migrated_at: Time.current
    )
    conn = AiToolsRagRun.connection
    vector = "[#{Array.new(4096, 0.1).join(',')}]"
    old_target_vector = "[#{Array.new(1024, 0.2).join(',')}]"
    conn.execute(
      %(INSERT INTO ai_tools_docs (account_id, "pageContent", metadata, embedding, embedding_1024) VALUES ) +
      %((#{account.id}, 'stored file text', '{"source":"file://only#page=1","site":"file://only#page=1"}'::jsonb, '#{vector}'::vector, '#{old_target_vector}'::vector))
    )
    conn.execute(
      'INSERT INTO ai_tools_rag_pages (account_id, url, site, content_hash, chunk_count) ' \
      "VALUES (#{account.id}, 'file://only#page=1', 'file://only#page=1', 'filehash', 1)"
    )
    cfg = indexer.instance_variable_get(:@cfg).merge(
      model_providers: current_providers, reindex_sites: [], sites: []
    )
    indexer.instance_variable_set(:@cfg, cfg)
    indexer.instance_variable_set(:@rag, { 'embeddingDimensions' => 1024, 'embeddingModel' => 'qwen/embed' })
    openrouter = instance_double(Ai::OpenRouter)
    allow(indexer).to receive(:embedder).and_return(openrouter)
    allow(openrouter).to receive(:embeddings) do |_model, inputs, dimensions: nil|
      { 'data' => inputs.map { { 'embedding' => [0.1] * dimensions } }, 'usage' => { 'prompt_tokens' => 10 } }
    end

    indexer.perform

    expect(file_source).to be_persisted
    expect(conn.select_value(
      "SELECT vector_dims(embedding_1024) FROM ai_tools_docs " \
      "WHERE account_id = #{account.id} AND metadata->>'source' = 'file://only#page=1'"
    )).to eq(1024)
    target_vector = "[#{Array.new(1024, 0.1).join(',')}]"
    expect(conn.select_value(
      "SELECT embedding_1024 <=> '#{target_vector}'::vector FROM ai_tools_docs " \
      "WHERE account_id = #{account.id} AND metadata->>'source' = 'file://only#page=1'"
    )).to eq(0.0)
    expect(Ai::RagEmbeddingIndex.migrated?(
      account.id, rag_settings: { 'embeddingDimensions' => 1024, 'embeddingModel' => 'qwen/embed' },
      model_providers: current_providers
    )).to be(true)
    expect(run.reload.embedding_migration_digest).to eq(
      Ai::RagEmbeddingIndex.migration_digest(indexer.instance_variable_get(:@rag), current_providers)
    )
  ensure
    AiToolsRagRun.connection.execute("DROP TABLE IF EXISTS #{indexer.send(:staging_table)}")
  end

  it 'does not consume the old attempt quota before crawling' do
    expect(AiTools::RagReindexQuota).not_to receive(:consume_for_run!)
    expect(indexer).to receive(:crawl_sites).and_return([])

    expect { indexer.perform }.to raise_error(RuntimeError, /No page content extracted/)
  end

  describe '#extract_image_refs' do
    it 'finds Next.js srcSet images and lazy-loaded image attributes' do
      html = <<~HTML
        <img alt="logo" srcSet="https://cdn.example.com/_next/image?url=a&amp;w=640 1x, https://cdn.example.com/b.png 2x">
        <img alt="lazy" data-src="https://cdn.example.com/lazy.png">
        <img alt="plain" src="/images/plain.png">
      HTML

      refs = indexer.send(:extract_image_refs, html, 'https://www.petopia.com.my/', 5)

      expect(refs.map { |ref| ref[:url] }).to eq(
        [
          'https://cdn.example.com/_next/image?url=a&w=640',
          'https://cdn.example.com/lazy.png',
          'https://www.petopia.com.my/images/plain.png'
        ]
      )
      expect(refs.map { |ref| ref[:alt] }).to eq(%w[logo lazy plain])
    end

    describe '#structured_chunks' do
      it 'keeps headings and FAQ question-answer pairs with section metadata' do
        chunks = indexer.send(
          :structured_chunks,
          "# Account\n\n## Refunds\n\nQ: Can I request a refund?\n\nA: Refunds are available within 30 days.",
          title: 'Help center'
        )

        expect(chunks).to contain_exactly(
          content: "Q: Can I request a refund?\n\nA: Refunds are available within 30 days.",
          title: 'Help center',
          section_path: 'Account > Refunds'
        )
      end
    end
  end

  describe '#index_file' do
    let(:file_source) do
      AiToolsRagSource.create!(
        account: account, name: 'petopia', is_active: true,
        default_value: { 'type' => 'rag_site', 'source_type' => 'file',
                         'source_key' => 'file://petopia', 'enabled' => true }
      )
    end

    it 'creates one ledger row and document set per PDF page' do
      file_source.create_rag_file!(
        account: account, filename: 'petopia.pdf', content_type: 'application/pdf',
        byte_size: 100, content: "[[PAGE:1]]\nPage one has enough readable content for an embedding chunk.\n\n[[PAGE:2]]\nPage two also has enough readable content for another embedding chunk."
      )
      allow(indexer).to receive(:embed_vectors) do |docs|
        [docs.map { |doc| [doc, Array.new(4096, 0.1)] }, 10]
      end

      allow(indexer).to receive(:build_page_records).and_call_original
      expect(indexer.index_file(file_source, force: true)).to be(true)

      pages = AiToolsRagRun.connection.select_values(
        "SELECT url FROM ai_tools_rag_pages WHERE account_id = #{account.id} AND url LIKE 'file://petopia#page=%' ORDER BY url"
      )
      expect(pages).to eq(['file://petopia#page=1', 'file://petopia#page=2'])
      sites = AiToolsRagRun.connection.select_values(
        "SELECT metadata->>'site' FROM ai_tools_docs WHERE account_id = #{account.id} ORDER BY 1"
      )
      expect(sites).to include('file://petopia#page=1', 'file://petopia#page=2')
    ensure
      AiToolsRagRun.connection.execute("DELETE FROM ai_tools_docs WHERE account_id = #{account.id}")
      AiToolsRagRun.connection.execute("DELETE FROM ai_tools_rag_pages WHERE account_id = #{account.id}")
    end
    # Only embedding settings are read from cfg, so stubbing them here covers a 1024-dimension account.
    it 'cuts a new 1024-dimension account over so vector search works after file uploads alone' do
      rag = { 'embeddingModel' => 'qwen/qwen3-embedding-8b', 'embeddingDimensions' => 1024 }
      indexer.instance_variable_set(:@rag, rag)
      file_source.create_rag_file!(
        account: account, filename: 'petopia.txt', content_type: 'text/plain', byte_size: 100,
        content: 'Sugar gliders need a balanced diet with the right calcium ratio.'
      )
      allow(indexer).to receive(:build_page_records).and_call_original
      allow(indexer).to receive(:embed_vectors) { |docs| [docs.map { |doc| [doc, Array.new(1024, 0.1)] }, 0] }

      indexer.index_file(file_source, force: true)

      expect(Ai::RagEmbeddingIndex.vector_search_compatible?(
               account.id, rag_settings: rag, model_providers: indexer.instance_variable_get(:@cfg)[:model_providers]
             )).to be(true)
    ensure
      AiToolsRagRun.connection.execute("DELETE FROM ai_tools_docs WHERE account_id = #{account.id}")
      AiToolsRagRun.connection.execute("DELETE FROM ai_tools_rag_pages WHERE account_id = #{account.id}")
    end
  end

  describe '#index_url_source' do
    let(:url_source) do
      AiToolsRagSource.create!(
        account: account, name: 'Gap fix: RON', is_active: true,
        default_value: { 'type' => 'rag_site', 'source_type' => 'url', 'url' => 'https://example.com/ron', 'enabled' => true }
      )
    end

    it 'replaces only that source\'s docs and ledger rows' do
      conn = ActiveRecord::Base.connection
      vector = "[#{Array.new(4096, 0.1).join(',')}]"
      %w[https://example.com https://example.com/ron].each do |site|
        conn.execute("INSERT INTO ai_tools_docs (account_id, \"pageContent\", metadata, embedding) VALUES (#{account.id}, 'old', '{\"site\":\"#{site}\"}'::jsonb, '#{vector}'::vector)")
      end
      page = { site: 'https://example.com/ron', url: 'https://example.com/ron', text: 'RON stands for remote online notarization.' }
      allow(indexer).to receive(:url_source_page).and_return(page)
      allow(indexer).to receive(:build_page_records).and_call_original
      allow(indexer).to receive(:embed_vectors) { |docs| [docs.map { |doc| [doc, Array.new(4096, 0.2)] }, 0] }

      expect(indexer.index_url_source(url_source)).to be(true)

      sites = conn.select_values("SELECT metadata->>'site' FROM ai_tools_docs WHERE account_id = #{account.id}")
      expect(sites).to include('https://example.com')
      expect(sites.count('https://example.com/ron')).to be >= 1
      expect(conn.select_values("SELECT \"pageContent\" FROM ai_tools_docs WHERE metadata->>'site' = 'https://example.com/ron' AND account_id = #{account.id}")).not_to include('old')
    end

    it 'ignores non-URL sources' do
      expect(indexer.index_url_source(source)).to be(false)
    end
  end

  describe 'frozen and inactive sources' do
    let(:vector) { Array.new(4096, 0.1) }

    def add_doc(indexer, site)
      indexer.send(:insert_row, { page_content: "#{site} old", metadata: { 'site' => site } }, vector, 'ai_tools_docs')
    end

    it 'skips frozen sources when crawling' do
      source.update!(value: source.default_value.merge('reindex_enabled' => false))

      expect(described_class.new(account, run).send(:enabled_sites)).to be_empty
    end

    it 'keeps inactive and frozen chunks during the index swap' do
      frozen = AiToolsRagSource.create!(account: account, name: 'frozen', is_active: true,
                                    default_value: { 'source_type' => 'website', 'url' => 'https://example.com/frozen',
                                                     'enabled' => true, 'reindex_enabled' => false })
      inactive = AiToolsRagSource.create!(account: account, name: 'inactive', is_active: true,
                                      default_value: { 'source_type' => 'website', 'url' => 'https://example.com/inactive',
                                                       'enabled' => false, 'reindex_enabled' => true })
      live = described_class.new(account, run)
      %w[https://example.com https://example.com/frozen https://example.com/inactive https://example.com/removed].each do |site|
        add_doc(live, site)
      end

      live.send(:prepare_staging)
      live.send(:insert_row, { page_content: 'new', metadata: { 'site' => 'https://example.com' } }, vector)
      live.send(:swap)

      sites = ActiveRecord::Base.connection.select_values(
        "SELECT metadata->>'site' FROM ai_tools_docs WHERE account_id = #{account.id}"
      )
      expect(sites).to include('https://example.com', 'https://example.com/frozen', 'https://example.com/inactive')
      expect(sites).not_to include('https://example.com/removed')
      expect(frozen.reload.config['reindex_enabled']).to be(false)
      expect(inactive.reload.config['enabled']).to be(false)
    ensure
      ActiveRecord::Base.connection.execute("DROP TABLE IF EXISTS #{live.send(:staging_table)}") if live
    end

    it 'finishes as a no-op success when every source is frozen' do
      source.update!(value: source.default_value.merge('reindex_enabled' => false))
      add_doc(described_class.new(account, run), 'https://example.com')

      described_class.new(account, run).perform

      expect(run.reload).to have_attributes(status: 'success', error: nil)
      expect(ActiveRecord::Base.connection.select_value(
        "SELECT count(*) FROM ai_tools_docs WHERE account_id = #{account.id}"
      ).to_i).to eq(1)
    end
  end
end
