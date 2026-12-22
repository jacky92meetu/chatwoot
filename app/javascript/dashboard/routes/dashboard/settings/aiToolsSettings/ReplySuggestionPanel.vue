<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { aiToolsReplySuggestionAPI } from 'dashboard/api/aiToolsSettings';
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
const dirty = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  dirty.value = false;
  enabled.value = data.reply_suggestion_enabled;
  maxPerDay.value = data.reply_suggestion_max_per_day;
  daily.value = data.reply_suggestion_daily || {};
  if (data.usage) usage.value = data.usage;
};

// Picks up limit changes made elsewhere (for example in the package) unless the admin is editing.
const applyUsage = data => {
  if (!dirty.value) {
    enabled.value = data.reply_suggestion_enabled;
    maxPerDay.value = data.reply_suggestion_max_per_day;
  }
  daily.value = data.reply_suggestion_daily || {};
  if (data.usage) usage.value = data.usage;
};

const load = async ({ usageOnly = false } = {}) => {
  if (!usageOnly) isLoading.value = true;
  try {
    const { data } = await aiToolsReplySuggestionAPI.getSettings();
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
    const { data } = await aiToolsReplySuggestionAPI.updateSettings({
      reply_suggestion_enabled: enabled.value,
      reply_suggestion_max_per_day:
        maxPerDay.value === '' ? 0 : maxPerDay.value,
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.SAVED'));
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
    <h4 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.TITLE') }}
    </h4>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        <Switch v-model="enabled" @change="dirty = true" />
        {{ t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.ENABLED') }}
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.MAX_PER_DAY') }}
        <input
          v-model.number="maxPerDay"
          type="number"
          min="0"
          max="10000"
          step="1"
          class="!mb-0 w-40"
          @input="dirty = true"
        />
      </label>
      <Button
        sm
        :label="t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.SAVE')"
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
        t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.DAILY_USAGE', {
          used: daily.used || 0,
          limit: daily.limit,
        })
      }}
    </p>
    <AiUsageSummary :usage="usage" feature="reply_suggestion" />
  </div>
</template>
