<script setup>
import { onMounted, ref } from 'vue';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { aiToolsAiUsageAPI } from 'dashboard/api/aiToolsSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import AiUsageSummary from './AiUsageSummary.vue';

defineProps({
  feature: { type: String, default: '' },
  showWhenEmpty: { type: Boolean, default: false },
  showTable: { type: Boolean, default: true },
});

const usage = ref(null);

const load = async () => {
  try {
    const { data } = await aiToolsAiUsageAPI.getSettings();
    usage.value = data || null;
  } catch {
    // Keep the previous summary if the account is not configured for AI usage.
  }
};

const { startRefetching } = useLiveRefresh(load, 15000);
useEmitter(AI_USAGE_CHANGED, load);

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <AiUsageSummary
    :usage="usage"
    :feature="feature"
    :show-when-empty="showWhenEmpty"
    :show-table="showTable"
  >
    <template #default="slotProps">
      <slot v-bind="slotProps" />
    </template>
  </AiUsageSummary>
</template>
