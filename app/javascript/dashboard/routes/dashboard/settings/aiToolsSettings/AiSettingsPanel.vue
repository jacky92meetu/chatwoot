<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import {
  aiToolsAiUnansweredQueriesAPI,
  aiToolsReplySuggestionAccountAPI,
} from 'dashboard/api/aiToolsSettings';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();
const gapFeature = ref({});
const gapSettings = ref({});
const replySuggestion = ref({});
const isLoading = ref(false);
const isSavingGapSettings = ref(false);
const isSavingReplySuggestion = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  const [gapResult, replyResult] = await Promise.allSettled([
    aiToolsAiUnansweredQueriesAPI.getSettings(),
    aiToolsReplySuggestionAccountAPI.getSettings(),
  ]);
  if (gapResult.status === 'fulfilled') {
    const { data } = gapResult.value;
    gapFeature.value = data.feature || {};
    gapSettings.value = data.settings || {};
  } else {
    useAlert(apiError(gapResult.reason));
  }
  if (replyResult.status === 'fulfilled') {
    replySuggestion.value = replyResult.value.data;
  } else {
    useAlert(apiError(replyResult.reason));
  }
  isLoading.value = false;
};

const saveGapSettings = async (changes, key, value) => {
  const previous = gapSettings.value[key];
  gapSettings.value = { ...gapSettings.value, [key]: value };
  isSavingGapSettings.value = true;
  try {
    const { data } =
      await aiToolsAiUnansweredQueriesAPI.updateSettings(changes);
    gapSettings.value = data.settings || {};
    useAlert(t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SETTINGS_SAVED'));
  } catch (error) {
    gapSettings.value = { ...gapSettings.value, [key]: previous };
    useAlert(apiError(error));
  } finally {
    isSavingGapSettings.value = false;
  }
};

const toggleAutoFix = value => {
  const next = !!value;
  saveGapSettings({ autoFix: next }, 'autoFix', next);
};
const toggleAutoApprove = value => {
  const next = !!value;
  saveGapSettings({ autoApprove: next }, 'autoApprove', next);
};

const toggleReplySuggestion = async value => {
  const next = !!value;
  const previous = replySuggestion.value.reply_suggestion_account_enabled;
  replySuggestion.value = {
    ...replySuggestion.value,
    reply_suggestion_account_enabled: next,
  };
  isSavingReplySuggestion.value = true;
  try {
    const { data } = await aiToolsReplySuggestionAccountAPI.updateSettings({
      reply_suggestion_account_enabled: next,
    });
    replySuggestion.value = data;
    useAlert(t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.SAVED'));
  } catch (error) {
    replySuggestion.value = {
      ...replySuggestion.value,
      reply_suggestion_account_enabled: previous,
    };
    useAlert(apiError(error));
  } finally {
    isSavingReplySuggestion.value = false;
  }
};

onMounted(load);
</script>

<template>
  <div :class="{ 'opacity-60': isLoading }">
    <section
      v-if="gapFeature.gap_fix_enabled && gapFeature.gap_auto_fix_enabled"
      class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    >
      <h3 class="mb-1 text-sm font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.TITLE') }}
      </h3>
      <p class="mb-3 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.DESCRIPTION') }}
      </p>
      <div class="flex flex-wrap items-center gap-x-6 gap-y-2">
        <div class="flex items-center gap-2 text-sm text-n-slate-12">
          <Switch
            :model-value="!!gapSettings.autoFix"
            :disabled="isSavingGapSettings || isLoading"
            @update:model-value="toggleAutoFix"
          />
          <span>{{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.AUTO_FIX') }}</span>
        </div>
        <div
          v-if="gapFeature.gap_auto_approve_enabled && gapSettings.autoFix"
          class="flex items-center gap-2 text-sm text-n-slate-12"
        >
          <Switch
            :model-value="!!gapSettings.autoApprove"
            :disabled="isSavingGapSettings || isLoading"
            @update:model-value="toggleAutoApprove"
          />
          <span>{{
            t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.AUTO_APPROVE')
          }}</span>
        </div>
      </div>
    </section>

    <section
      v-if="replySuggestion.reply_suggestion_enabled"
      class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    >
      <h3 class="mb-1 text-sm font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.TITLE') }}
      </h3>
      <p class="mb-3 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.DESCRIPTION') }}
      </p>
      <div class="flex items-center gap-2 text-sm text-n-slate-12">
        <Switch
          :model-value="!!replySuggestion.reply_suggestion_account_enabled"
          :disabled="isSavingReplySuggestion || isLoading"
          @update:model-value="toggleReplySuggestion"
        />
        <span>{{ t('AI_TOOLS_SETTINGS.REPLY_SUGGESTION.ENABLED') }}</span>
      </div>
    </section>
  </div>
</template>
