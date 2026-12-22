<script setup>
import { useI18n } from 'vue-i18n';
import SpokeLimitsPanel from './SpokeLimitsPanel.vue';
import SpokeRoutingPanel from './SpokeRoutingPanel.vue';
import SpokeDescribePanel from './SpokeDescribePanel.vue';

const { t } = useI18n();
</script>

<template>
  <div class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3">
    <h3 class="mb-1 text-base font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.SPOKE_SETTINGS.TITLE') }}
    </h3>
    <p class="mb-4 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.SPOKE_SETTINGS.DESCRIPTION') }}
    </p>
    <SpokeLimitsPanel />
    <hr class="my-4 border-n-slate-3" />
    <SpokeRoutingPanel />
    <hr class="my-4 border-n-slate-3" />
    <SpokeDescribePanel />
  </div>
</template>
