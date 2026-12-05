import { frontendURL } from '../../../../helper/URLHelper';

import SettingsWrapper from '../SettingsWrapper.vue';
import Index from './Index.vue';
import Playground from './Playground.vue';
import KnowledgeGaps from './KnowledgeGaps.vue';
import IntentRules from './IntentRules.vue';

const buildRoute = ({ path, name, resource }) => ({
  path: frontendURL(`accounts/:accountId/settings/${path}`),
  component: SettingsWrapper,
  children: [
    {
      path: '',
      name,
      meta: {
        permissions: ['administrator'],
        n8nResource: resource,
      },
      component: Index,
    },
  ],
});

export default {
  routes: [
    buildRoute({
      path: 'hub-global-vars',
      name: 'n8n_hub_global_vars',
      resource: 'globalVars',
    }),
    buildRoute({
      path: 'spoke-configs',
      name: 'n8n_spoke_configs',
      resource: 'spokeConfigs',
    }),
    buildRoute({
      path: 'rag',
      name: 'n8n_rag',
      resource: 'ragSources',
    }),
    {
      path: frontendURL('accounts/:accountId/settings/ai-knowledge-gaps'),
      component: SettingsWrapper,
      children: [
        {
          path: '',
          name: 'n8n_ai_knowledge_gaps',
          meta: { permissions: ['administrator'] },
          component: KnowledgeGaps,
        },
      ],
    },
    {
      path: frontendURL('accounts/:accountId/settings/ai-intents'),
      component: SettingsWrapper,
      children: [
        {
          path: '',
          name: 'n8n_ai_intents',
          meta: { permissions: ['administrator'] },
          component: IntentRules,
        },
      ],
    },
    {
      path: frontendURL('accounts/:accountId/settings/ai-playground'),
      component: SettingsWrapper,
      children: [
        {
          path: '',
          name: 'n8n_ai_playground',
          meta: { permissions: ['administrator'] },
          component: Playground,
        },
      ],
    },
  ],
};
