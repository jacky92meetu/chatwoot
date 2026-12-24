<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import MessageSettingsPanel from './MessageSettingsPanel.vue';
import BehaviorSettingsPanel from './BehaviorSettingsPanel.vue';
import BuiltinIntentsPanel from './BuiltinIntentsPanel.vue';
import ModelProvidersPanel from './ModelProvidersPanel.vue';
import RagSettingsPanel from './RagSettingsPanel.vue';
import PackageLimitPanel from './PackageLimitPanel.vue';
import AiCachePanel from './AiCachePanel.vue';
import SpokeSettingsPanel from './SpokeSettingsPanel.vue';
import SpokeAllowedHostsPanel from './SpokeAllowedHostsPanel.vue';
import HumanTakeoverPanel from './HumanTakeoverPanel.vue';
import PlaygroundLimitPanel from './PlaygroundLimitPanel.vue';
import GapFeaturePanel from './GapFeaturePanel.vue';
import ReplySuggestionPanel from './ReplySuggestionPanel.vue';
import AiOnlyModePanel from './AiOnlyModePanel.vue';
import OpenRouterKeyPanel from './OpenRouterKeyPanel.vue';
import PiiSettingsPanel from './PiiSettingsPanel.vue';
import RateLimitSettingsPanel from './RateLimitSettingsPanel.vue';
import DebugSettingsPanel from './DebugSettingsPanel.vue';
import AiActionChargesPanel from './AiActionChargesPanel.vue';
import AiUsagePanel from './AiUsagePanel.vue';
import SpokeDescribePanel from './SpokeDescribePanel.vue';
import SpokeLimitsPanel from './SpokeLimitsPanel.vue';
import SpokeRoutingPanel from './SpokeRoutingPanel.vue';

defineProps({
  showDateFilter: { type: Boolean, default: false },
});

const { t } = useI18n();
const activeTab = ref(0);

const tabs = computed(() => [
  { key: 'usage', label: t('AI_TOOLS_SETTINGS.TABS.USAGE') },
  { key: 'assistant', label: t('AI_TOOLS_SETTINGS.TABS.ASSISTANT_BEHAVIOUR') },
  { key: 'models', label: t('AI_TOOLS_SETTINGS.TABS.MODELS_PROVIDERS') },
  { key: 'knowledge', label: t('AI_TOOLS_SETTINGS.TABS.KNOWLEDGE_SPOKES') },
  { key: 'limits', label: t('AI_TOOLS_SETTINGS.TABS.LIMITS_BILLING') },
  { key: 'gaps', label: t('AI_TOOLS_SETTINGS.TABS.GAPS_REPLIES') },
  { key: 'advanced', label: t('AI_TOOLS_SETTINGS.TABS.FEATURES_ADVANCED') },
]);

const activeKey = computed(() => tabs.value[activeTab.value]?.key || 'usage');

const onTabChange = tab => {
  const index = tabs.value.findIndex(item => item.key === tab.key);
  if (index !== -1) activeTab.value = index;
};
</script>

<template>
  <div>
    <div class="mb-3 overflow-x-auto">
      <TabBar
        :tabs="tabs"
        :initial-active-tab="activeTab"
        @tab-changed="onTabChange"
      />
    </div>

    <section v-show="activeKey === 'usage'">
      <AiUsagePanel :show-date-filter="showDateFilter" />
    </section>
    <section v-show="activeKey === 'assistant'">
      <MessageSettingsPanel />
      <BuiltinIntentsPanel />
      <BehaviorSettingsPanel />
      <PiiSettingsPanel />
    </section>
    <section v-show="activeKey === 'models'">
      <ModelProvidersPanel />
      <OpenRouterKeyPanel />
      <RateLimitSettingsPanel />
    </section>
    <section v-show="activeKey === 'knowledge'">
      <RagSettingsPanel />
      <SpokeSettingsPanel />
      <SpokeAllowedHostsPanel />
      <SpokeDescribePanel />
      <SpokeLimitsPanel />
      <SpokeRoutingPanel />
      <AiCachePanel />
    </section>
    <section v-show="activeKey === 'limits'">
      <PackageLimitPanel />
      <PlaygroundLimitPanel />
      <AiActionChargesPanel />
    </section>
    <section v-show="activeKey === 'gaps'">
      <GapFeaturePanel />
      <ReplySuggestionPanel />
    </section>
    <section v-show="activeKey === 'advanced'">
      <HumanTakeoverPanel />
      <AiOnlyModePanel />
      <DebugSettingsPanel />
    </section>
  </div>
</template>
