<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { n8nSpokeDescribeAPI } from 'dashboard/api/n8nSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import AiUsageSummary from './AiUsageSummary.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();

const enabled = ref(true);
const maxPerDay = ref(0);
const daily = ref({});
const usage = ref(null);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const apply = data => {
  enabled.value = data.spoke_ai_describe_enabled;
  maxPerDay.value = data.spoke_ai_describe_max_per_day;
  daily.value = data.spoke_ai_describe_daily || {};
  if (data.usage) usage.value = data.usage;
};

const applyUsage = data => {
  daily.value = data.spoke_ai_describe_daily || {};
  if (data.usage) usage.value = data.usage;
};

const load = async ({ usageOnly = false } = {}) => {
  if (!usageOnly) isLoading.value = true;
  try {
    const { data } = await n8nSpokeDescribeAPI.getSettings();
    if (usageOnly) applyUsage(data);
    else apply(data);
  } catch (error) {
    if (!usageOnly) useAlert(apiError(error));
  } finally {
    if (!usageOnly) isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nSpokeDescribeAPI.updateSettings({
      spoke_ai_describe_enabled: enabled.value,
      spoke_ai_describe_max_per_day:
        maxPerDay.value === '' ? 0 : maxPerDay.value,
    });
    apply(data);
    useAlert(t('N8N_SETTINGS.SPOKE_DESCRIBE.SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

const refreshUsage = () => load({ usageOnly: true });
const { startRefetching } = useLiveRefresh(refreshUsage, 15000);
useEmitter(AI_USAGE_CHANGED, refreshUsage);

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <div :class="{ 'opacity-60': isLoading }">
    <h4 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('N8N_SETTINGS.SPOKE_DESCRIBE.TITLE') }}
    </h4>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.SPOKE_DESCRIBE.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        <Switch v-model="enabled" />
        {{ t('N8N_SETTINGS.SPOKE_DESCRIBE.ENABLED') }}
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.SPOKE_DESCRIBE.MAX_PER_DAY') }}
        <input
          v-model.number="maxPerDay"
          type="number"
          min="0"
          max="10000"
          step="1"
          class="!mb-0 w-40"
        />
      </label>
      <Button
        sm
        :label="t('N8N_SETTINGS.SPOKE_DESCRIBE.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
    <p
      v-if="daily.limit > 0"
      class="mt-2 mb-0 text-xs"
      :class="daily.reached ? 'text-n-amber-11' : 'text-n-slate-11'"
    >
      {{
        t('N8N_SETTINGS.SPOKE_DESCRIBE.DAILY_REMAINING', {
          remaining: Math.max(daily.limit - daily.used, 0),
          limit: daily.limit,
        })
      }}
    </p>
    <AiUsageSummary :usage="usage" feature="spoke_describe" />
  </div>
</template>
