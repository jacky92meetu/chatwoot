<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsSpokeRoutingAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();

const fields = [
  { key: 'candidates', label: 'CANDIDATES', min: 2, max: 30 },
  { key: 'topK', label: 'TOP_K', min: 1, max: 10 },
  { key: 'directScore', label: 'DIRECT_SCORE', min: 50, max: 100 },
  { key: 'directMargin', label: 'DIRECT_MARGIN', min: 0, max: 100 },
];

const values = ref({});
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsSpokeRoutingAPI.getSettings();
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
    const { data } = await aiToolsSpokeRoutingAPI.updateSettings(values.value);
    values.value = data;
    useAlert(t('AI_TOOLS_SETTINGS.SPOKE_ROUTING.SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

onMounted(load);
</script>

<template>
  <div :class="{ 'opacity-60': isLoading }">
    <h4 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.SPOKE_ROUTING.TITLE') }}
    </h4>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.SPOKE_ROUTING.DESCRIPTION') }}
    </p>
    <div class="flex flex-col gap-2 mb-3">
      <div class="flex items-center justify-between gap-4">
        <span class="text-sm text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.SPOKE_ROUTING.ENABLED') }}
        </span>
        <Switch v-model="values.enabled" />
      </div>
      <div class="flex items-center justify-between gap-4">
        <span class="text-sm text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.SPOKE_ROUTING.RERANK') }}
        </span>
        <Switch v-model="values.rerank" :disabled="!values.enabled" />
      </div>
    </div>
    <div class="flex flex-wrap items-end gap-4">
      <label
        v-for="field in fields"
        :key="field.key"
        class="text-xs text-n-slate-11"
      >
        {{ t(`AI_TOOLS_SETTINGS.SPOKE_ROUTING.${field.label}`) }}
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
        :label="t('AI_TOOLS_SETTINGS.SPOKE_ROUTING.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.SPOKE_ROUTING.HINT') }}
    </p>
  </div>
</template>
