<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nBehaviorSettingsAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const behavior = ref({
  maxAnswerChars: 5000,
  maxAnswerTokens: 1200,
  showAiDisclaimer: false,
  confirmBeforeHandoff: true,
  handoffWhenAgentOnline: true,
});
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nBehaviorSettingsAPI.getSettings();
    behavior.value = { ...behavior.value, ...(data.behavior || {}) };
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nBehaviorSettingsAPI.updateSettings({
      behavior: behavior.value,
    });
    behavior.value = { ...behavior.value, ...(data.behavior || {}) };
    useAlert(t('N8N_SETTINGS.BEHAVIOR_SETTINGS.SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

onMounted(load);
</script>

<template>
  <div
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    :class="{ 'opacity-60': isLoading }"
  >
    <div class="flex flex-wrap items-start justify-between gap-3 mb-3">
      <div>
        <h3 class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('N8N_SETTINGS.BEHAVIOR_SETTINGS.TITLE') }}
        </h3>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.BEHAVIOR_SETTINGS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('N8N_SETTINGS.BEHAVIOR_SETTINGS.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading || isSaving"
        @click="save"
      />
    </div>
    <div class="grid grid-cols-1 gap-3 mb-3 md:grid-cols-2">
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.BEHAVIOR_SETTINGS.MAX_CHARS') }}
        <input
          v-model.number="behavior.maxAnswerChars"
          type="number"
          min="100"
          max="200000"
          class="!mb-0 w-full"
        />
      </label>
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.BEHAVIOR_SETTINGS.MAX_TOKENS') }}
        <input
          v-model.number="behavior.maxAnswerTokens"
          type="number"
          min="50"
          max="8000"
          class="!mb-0 w-full"
        />
      </label>
    </div>
    <div class="flex flex-wrap gap-4">
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        <input v-model="behavior.showAiDisclaimer" type="checkbox" class="!mb-0" />
        {{ t('N8N_SETTINGS.BEHAVIOR_SETTINGS.SHOW_DISCLAIMER') }}
      </label>
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        <input v-model="behavior.confirmBeforeHandoff" type="checkbox" class="!mb-0" />
        {{ t('N8N_SETTINGS.BEHAVIOR_SETTINGS.CONFIRM_HANDOFF') }}
      </label>
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        <input v-model="behavior.handoffWhenAgentOnline" type="checkbox" class="!mb-0" />
        {{ t('N8N_SETTINGS.BEHAVIOR_SETTINGS.HANDOFF_ONLINE') }}
      </label>
    </div>
  </div>
</template>