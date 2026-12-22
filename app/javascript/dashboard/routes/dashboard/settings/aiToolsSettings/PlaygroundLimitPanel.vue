<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useCountdown } from 'dashboard/composables/useCountdown';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { aiToolsPlaygroundLimitAPI } from 'dashboard/api/aiToolsSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import AiUsageSummary from './AiUsageSummary.vue';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const maxReplies = ref(0);
const daily = ref({});
const usage = ref(null);
const isLoading = ref(false);
const isSaving = ref(false);

const dailySeconds = computed(() => daily.value.seconds_until_available || 0);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  maxReplies.value = data.playground_max_replies_per_day;
  daily.value = data.playground_daily || {};
  if (data.usage) usage.value = data.usage;
};

const applyUsage = data => {
  daily.value = data.playground_daily || {};
  if (data.usage) usage.value = data.usage;
};

const load = async ({ usageOnly = false } = {}) => {
  if (!usageOnly) isLoading.value = true;
  try {
    const { data } = await aiToolsPlaygroundLimitAPI.getSettings();
    if (usageOnly) applyUsage(data);
    else apply(data);
  } catch (error) {
    if (!usageOnly) useAlert(apiError(error));
  } finally {
    if (!usageOnly) isLoading.value = false;
  }
};

const dailyCountdown = useCountdown(dailySeconds, () =>
  load({ usageOnly: true })
);

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await aiToolsPlaygroundLimitAPI.updateSettings({
      playground_max_replies_per_day:
        maxReplies.value === '' ? 0 : maxReplies.value,
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.SAVED'));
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
  <div
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    :class="{ 'opacity-60': isLoading }"
  >
    <h3 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.MAX_REPLIES') }}
        <input
          v-model.number="maxReplies"
          type="number"
          min="0"
          max="10000"
          step="1"
          class="!mb-0 w-40"
        />
      </label>
      <Button
        sm
        :label="t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.SAVE')"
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
        t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.DAILY_USAGE', {
          used: daily.used || 0,
          limit: daily.limit,
        })
      }}
      <template v-if="daily.reached && dailyCountdown.active.value">
        {{
          t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.NEXT_IN', {
            time: dailyCountdown.text.value,
          })
        }}
      </template>
    </p>
    <AiUsageSummary :usage="usage" feature="playground" />
  </div>
</template>
