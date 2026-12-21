/* global axios */
import ApiClient from './ApiClient';

class AiReplySuggestionAPI extends ApiClient {
  constructor() {
    super('conversations', { accountScoped: true });
  }

  getStatus(conversationId) {
    return axios.get(`${this.url}/${conversationId}/ai_reply_suggestion`);
  }

  generate(conversationId, instruction = '') {
    return axios.post(`${this.url}/${conversationId}/ai_reply_suggestion`, {
      instruction,
    });
  }
}

export default new AiReplySuggestionAPI();
