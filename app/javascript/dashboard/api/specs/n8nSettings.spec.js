import {
  n8nHubConfigsAPI,
  n8nAiUnansweredQueriesAPI,
  n8nRagUploadSettingsAPI,
} from '../n8nSettings';

describe('N8nSettingsAPI', () => {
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
    n8nHubConfigsAPI.setSuperAdminAccount(null);
    vi.clearAllMocks();
  });

  it('uses the authenticated global axios client for hub configs', async () => {
    await n8nHubConfigsAPI.get();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/1/n8n_hub_configs',
      undefined
    );
  });

  it('resolves account context from the Super Admin AI Hub URL', async () => {
    window.history.pushState({}, '', '/super_admin/ai_packages/7/ai_hub');

    await n8nHubConfigsAPI.get();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/7/n8n_hub_configs',
      undefined
    );
  });

  it('uses the Super Admin AI Hub endpoint when configured', async () => {
    n8nHubConfigsAPI.setSuperAdminAccount(7);

    await n8nHubConfigsAPI.get();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/super_admin/ai_packages/7/hub_configs',
      undefined
    );
  });

  it('uses the Super Admin endpoint for RAG upload settings', async () => {
    n8nRagUploadSettingsAPI.setSuperAdminAccount(7);

    await n8nRagUploadSettingsAPI.getSettings();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/super_admin/ai_packages/7/rag_upload_settings'
    );
    n8nRagUploadSettingsAPI.setSuperAdminAccount(null);
  });

  it('passes filters through the global axios client', async () => {
    await n8nAiUnansweredQueriesAPI.get({ status: 'open', page: 2 });

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/1/n8n_ai_unanswered_queries',
      { params: { status: 'open', page: 2 } }
    );
  });
});
