<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsHumanTakeoverAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();

const values = ref({
  enabled: true,
  minutes: 60,
  keyword: '/ai',
  auto_return: false,
});
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsHumanTakeoverAPI.getSettings();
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
    const { data } = await aiToolsHumanTakeoverAPI.updateSettings(values.value);
    values.value = data;
    useAlert(t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.SAVED'));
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
    <h3 class="mb-1 text-base font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.DESCRIPTION') }}
    </p>
    <div class="flex items-center justify-between gap-4 mb-3">
      <span class="text-sm text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.ENABLED') }}
      </span>
      <Switch v-model="values.enabled" />
    </div>
    <div class="flex items-center justify-between gap-4 mb-3">
      <span class="text-sm text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.AUTO_RETURN') }}
      </span>
      <Switch v-model="values.auto_return" />
    </div>
    <div class="flex flex-wrap items-end gap-4">
      <label class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.MINUTES') }}
        <input
          v-model.number="values.minutes"
          type="number"
          min="1"
          max="1440"
          step="1"
          class="!mb-0 w-56"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.KEYWORD') }}
        <input v-model="values.keyword" type="text" class="!mb-0 w-56" />
      </label>
      <Button
        sm
        :label="t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.HUMAN_TAKEOVER.HINT') }}
    </p>
  </div>
</template>
