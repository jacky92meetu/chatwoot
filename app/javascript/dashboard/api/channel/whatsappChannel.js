/* global axios */
import ApiClient from '../ApiClient';

class WhatsappChannel extends ApiClient {
  constructor() {
    super('whatsapp', { accountScoped: true });
  }

  getLocalWhatsappConnectionForInbox(inboxId) {
    return axios.get(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/inbox/${inboxId}`
    );
  }

  getWhatsappGroups(inboxId) {
    return axios.get(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/inbox/${inboxId}/groups`
    );
  }

  getWhatsappAudience(inboxId) {
    return axios.get(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/inbox/${inboxId}/audience`
    );
  }

  reconnectLocalWhatsappForInbox(inboxId) {
    return axios.post(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/inbox/${inboxId}/reconnect`
    );
  }

  connectLocalWhatsapp(params) {
    return axios.post(`${this.baseUrl()}/whatsapp/local_whatsapp_connections`, params);
  }

  getLocalWhatsappConnection(id) {
    return axios.get(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/${id}`
    );
  }

  reconnectLocalWhatsapp(id) {
    return axios.post(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/${id}/reconnect`
    );
  }

  deleteLocalWhatsappConnection(id) {
    return axios.delete(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/${id}`
    );
  }

  disconnectLocalWhatsapp(id) {
    return axios.post(
      `${this.baseUrl()}/whatsapp/local_whatsapp_connections/${id}/disconnect`
    );
  }

  createEmbeddedSignup(params) {
    return axios.post(`${this.baseUrl()}/whatsapp/authorization`, params);
  }

  requestEmbeddedSignupAccess(useCase) {
    return axios.post(`${this.baseUrl()}/whatsapp/access_request`, {
      use_case: useCase,
    });
  }

  reauthorizeWhatsApp({ inboxId, ...params }) {
    return axios.post(`${this.baseUrl()}/whatsapp/authorization`, {
      ...params,
      inbox_id: inboxId,
    });
  }

  previewManualSetup(params) {
    return axios.post(`${this.baseUrl()}/whatsapp/manual/preview`, params);
  }

  connectManualSetup(params) {
    return axios.post(`${this.baseUrl()}/whatsapp/manual/connect`, params);
  }

  getManualWebhookStatus(inboxId) {
    return axios.get(
      `${this.baseUrl()}/whatsapp/manual/${inboxId}/webhook_status`
    );
  }

  setupManualWebhook(inboxId) {
    return axios.post(
      `${this.baseUrl()}/whatsapp/manual/${inboxId}/setup_webhook`
    );
  }
}

export default new WhatsappChannel();
