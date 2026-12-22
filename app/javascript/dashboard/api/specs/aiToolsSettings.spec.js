import {
  aiToolsHubConfigsAPI,
  aiToolsAiUnansweredQueriesAPI,
  aiToolsRagUploadSettingsAPI,
} from '../aiToolsSettings';

describe('AiToolsSettingsAPI', () => {
  const originalAxios = window.axios;
  const axiosMock = {
    get: vi.fn(() => Promise.resolve({ data: {} })),
    post: vi.fn(() => Promise.resolve({ data: {} })),
  };

  beforeEach(() => {
    window.axios = axiosMock;
    window.history.pushState(
      {},
      '',
      '/app/accounts/1/settings/ai-knowledge-gaps'
    );
  });

  afterEach(() => {
    window.axios = originalAxios;
    aiToolsHubConfigsAPI.setSuperAdminAccount(null);
    vi.clearAllMocks();
  });

  it('uses the authenticated global axios client for hub configs', async () => {
    await aiToolsHubConfigsAPI.get();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/1/ai_tools_hub_configs',
      undefined
    );
  });

  it('resolves account context from the Super Admin AI Hub URL', async () => {
    window.history.pushState({}, '', '/super_admin/ai_packages/7/ai_hub');

    await aiToolsHubConfigsAPI.get();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/7/ai_tools_hub_configs',
      undefined
    );
  });

  it('uses the Super Admin AI Hub endpoint when configured', async () => {
    aiToolsHubConfigsAPI.setSuperAdminAccount(7);

    await aiToolsHubConfigsAPI.get();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/super_admin/ai_packages/7/hub_configs',
      undefined
    );
  });

  it('uses the Super Admin endpoint for RAG upload settings', async () => {
    aiToolsRagUploadSettingsAPI.setSuperAdminAccount(7);

    await aiToolsRagUploadSettingsAPI.getSettings();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/super_admin/ai_packages/7/rag_upload_settings'
    );
    aiToolsRagUploadSettingsAPI.setSuperAdminAccount(null);
  });

  it('passes filters through the global axios client', async () => {
    await aiToolsAiUnansweredQueriesAPI.get({ status: 'open', page: 2 });

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/1/ai_tools_ai_unanswered_queries',
      { params: { status: 'open', page: 2 } }
    );
  });
});
