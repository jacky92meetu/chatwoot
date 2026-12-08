<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nSpokeLimitsAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const fields = [
  { key: 'maxRequestChars', label: 'MAX_REQUEST_CHARS', min: 100, max: 200000 },
  { key: 'maxResponseKb', label: 'MAX_RESPONSE_KB', min: 1, max: 5000 },
  { key: 'maxLlmInputTokens', label: 'MAX_LLM_INPUT', min: 200, max: 100000 },
  { key: 'maxLlmOutputTokens', label: 'MAX_LLM_OUTPUT', min: 50, max: 8000 },
  {
    key: 'maxIntentOutputTokens',
    label: 'MAX_INTENT_OUTPUT',
    min: 50,
    max: 1000,
  },
];

const values = ref({});
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nSpokeLimitsAPI.getSettings();
    values.value = data;
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nSpokeLimitsAPI.updateSettings(values.value);
    values.value = data;
    useAlert(t('N8N_SETTINGS.SPOKE_LIMITS.SAVED'));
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
    <h3 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('N8N_SETTINGS.SPOKE_LIMITS.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.SPOKE_LIMITS.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label
        v-for="field in fields"
        :key="field.key"
        class="text-xs text-n-slate-11"
      >
        {{ t(`N8N_SETTINGS.SPOKE_LIMITS.${field.label}`) }}
        <input
          v-model.number="values[field.key]"
          type="number"
          :min="field.min"
          :max="field.max"
          step="1"
          class="!mb-0 w-56"
        />
      </label>
      <Button
        sm
        :label="t('N8N_SETTINGS.SPOKE_LIMITS.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.SPOKE_LIMITS.HINT') }}
    </p>
  </div>
</template>
