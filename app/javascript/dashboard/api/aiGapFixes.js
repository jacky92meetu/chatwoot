/* global axios */
import ApiClient from './ApiClient';

class AiGapFixesAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  list(conversationId) {
    return axios.get(`${this.url}/${conversationId}/ai_gap_fixes`);
  }

  approve(conversationId, id, payload = {}) {
    return axios.post(
      `${this.url}/${conversationId}/ai_gap_fixes/${id}/approve`,
      payload
    );
  }
}

export default new AiGapFixesAPI();
