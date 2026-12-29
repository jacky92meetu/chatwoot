const FEATURE_HELP_URLS = {
  agent_bots: 'https://chwt.app/hc/agent-bots',
  agents: 'https://chwt.app/hc/agents',
  audit_logs: 'https://chwt.app/hc/audit-logs',
  campaigns: 'https://chwt.app/hc/campaigns',
  canned_responses: 'https://chwt.app/hc/canned',
  channel_email: 'https://chwt.app/hc/email',
  channel_facebook: 'https://chwt.app/hc/fb',
  custom_attributes: 'https://chwt.app/hc/custom-attributes',
  dashboard_apps: 'https://chwt.app/hc/dashboard-apps',
  help_center: 'https://chwt.app/hc/help-center',
  inboxes: 'https://chwt.app/hc/inboxes',
  integrations: 'https://chwt.app/hc/integrations',
  labels: 'https://chwt.app/hc/labels',
  macros: 'https://chwt.app/hc/macros',
  reports: 'https://chwt.app/hc/reports',
  sla: 'https://chwt.app/hc/sla',
  team_management: 'https://chwt.app/hc/teams',
  webhook: 'https://chwt.app/hc/webhooks',
  whatsapp_templates:
    'https://www.chatwoot.com/hc/user-guide/articles/1754940076-whatsapp-templates',
  billing: 'https://chwt.app/pricing',
  saml: 'https://chwt.app/hc/saml',
  captain: 'https://chwt.app/captain-docs',
  captain_billing: 'https://chwt.app/hc/captain_billing',
  shopify: 'https://chwt.app/hc/shopify',
};

const AI_FEATURE_DOC_PATHS = {
  ai_knowledge_base: '/docs/ai/knowledge-sources/',
  ai_knowledge_gaps: '/docs/ai/knowledge-gaps/',
  ai_keyword_rules: '/docs/ai/faq-and-keyword-rules/',
  ai_settings: '/docs/ai/ai-settings/',
  ai_spoke_apis: '/docs/ai/spokes-and-apis/',
  ai_playground: '/docs/ai/playground/',
  ai_replies: '/docs/ai/ai-replies-and-suggestions/',
  ai_human_takeover: '/docs/ai/human-takeover/',
};

const DEFAULT_DOCS_BASE_URL = 'http://localhost:8888';

function docsBaseUrl() {
  const config = typeof window !== 'undefined' ? window.globalConfig : null;
  const baseUrl =
    config?.BRAND_URL || config?.WIDGET_BRAND_URL || DEFAULT_DOCS_BASE_URL;
  return String(baseUrl).replace(/\/+$/, '');
}

export function getHelpUrlForFeature(featureName) {
  const docPath = AI_FEATURE_DOC_PATHS[featureName];
  if (docPath) return `${docsBaseUrl()}${docPath}`;

  return FEATURE_HELP_URLS[featureName];
}
