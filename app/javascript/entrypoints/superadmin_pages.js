import '@chatwoot/viz/style.css';
import 'floating-vue/dist/style.css';
import { createApp, h } from 'vue';
import { createI18n } from 'vue-i18n';
import VueDOMPurifyHTML from 'vue-dompurify-html';
import FloatingVue from 'floating-vue';
import axios from 'axios';

import WootUiKit from 'dashboard/components';
import en from 'dashboard/i18n/locale/en';
import createAxios from 'dashboard/helper/APIHelper';
import PlaygroundIndex from '../superadmin_pages/views/playground/Index.vue';
import DashboardIndex from '../superadmin_pages/views/dashboard/Index.vue';
import AiHubIndex from '../superadmin_pages/views/ai_hub/Index.vue';

window.axios = createAxios(axios);
const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content;
if (csrfToken) {
  window.axios.defaults.headers.common['X-CSRF-Token'] = csrfToken;
}

const i18n = createI18n({
  legacy: false,
  locale: 'en',
  messages: { en },
});

const ComponentMapping = {
  PlaygroundIndex: PlaygroundIndex,
  DashboardIndex: DashboardIndex,
  AiHubIndex: AiHubIndex,
};

const renderComponent = (componentName, props) => {
  const app = createApp({
    data() {
      return { props: props };
    },
    render() {
      return h(ComponentMapping[componentName], { componentData: this.props });
    },
  });

  app.use(i18n);
  app.use(WootUiKit);
  app.use(VueDOMPurifyHTML);
  app.use(FloatingVue);
  app.mount('#app');
};

document.addEventListener('DOMContentLoaded', () => {
  const element = document.getElementById('app');
  if (element) {
    const componentName = element.dataset.componentName;
    const props = JSON.parse(element.dataset.props);
    renderComponent(componentName, props);
  }
});
