import { n8nHubConfigsAPI, n8nAiUnansweredQueriesAPI } from '../n8nSettings';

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
    vi.clearAllMocks();
  });

  it('uses the authenticated global axios client for hub configs', async () => {
    await n8nHubConfigsAPI.get();

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/1/n8n_hub_configs',
      undefined
    );
  });

  it('passes filters through the global axios client', async () => {
    await n8nAiUnansweredQueriesAPI.get({ status: 'open', page: 2 });

    expect(axiosMock.get).toHaveBeenCalledWith(
      '/api/v1/accounts/1/n8n_ai_unanswered_queries',
      { params: { status: 'open', page: 2 } }
    );
  });
});
