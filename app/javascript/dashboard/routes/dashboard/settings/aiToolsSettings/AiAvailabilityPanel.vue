<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsAiAvailabilityAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const savedEnabled = ref(true);
const enabled = ref(true);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.ERROR');

const apply = data => {
  savedEnabled.value = data.ai_enabled !== false;
  enabled.value = savedEnabled.value;
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsAiAvailabilityAPI.getSettings();
    apply(data);
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  if (enabled.value === savedEnabled.value) return;
  const confirmMessage = enabled.value
    ? t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.ENABLE_CONFIRM')
    : t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.DISABLE_CONFIRM');
  // eslint-disable-next-line no-alert
  if (!window.confirm(confirmMessage)) return;

  isSaving.value = true;
  try {
    const { data } = await aiToolsAiAvailabilityAPI.updateSettings(
      enabled.value
    );
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.SAVED'));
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
      {{ t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-3">
      <label class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.LABEL') }}
        <select
          v-model="enabled"
          class="!mb-0 block min-w-36 text-sm"
          :disabled="isLoading || isSaving"
        >
          <option :value="true">
            {{ t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.ENABLED') }}
          </option>
          <option :value="false">
            {{ t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.DISABLED') }}
          </option>
        </select>
      </label>
      <Button
        sm
        :color="enabled ? 'teal' : 'ruby'"
        :label="t('AI_TOOLS_SETTINGS.AI_AVAILABILITY.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading || isSaving || enabled === savedEnabled"
        @click="save"
      />
    </div>
  </div>
</template>
