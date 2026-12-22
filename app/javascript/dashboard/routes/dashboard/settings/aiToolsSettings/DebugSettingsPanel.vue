<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsDebugSettingsAPI } from 'dashboard/api/aiToolsSettings';

const { t } = useI18n();
const enabled = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsDebugSettingsAPI.getSettings();
    enabled.value = !!data.is_debug;
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const toggle = async event => {
  const next = event.target.checked;
  isSaving.value = true;
  try {
    const { data } = await aiToolsDebugSettingsAPI.updateSettings({
      is_debug: next,
    });
    enabled.value = !!data.is_debug;
    useAlert(t('AI_TOOLS_SETTINGS.DEBUG_SETTINGS.SAVED'));
  } catch (error) {
    enabled.value = !next;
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
    <label class="flex items-start gap-3 cursor-pointer">
      <input
        type="checkbox"
        class="mt-1 !mb-0"
        :checked="enabled"
        :disabled="isLoading || isSaving"
        @change="toggle"
      />
      <span>
        <span class="block mb-1 text-sm font-medium text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.DEBUG_SETTINGS.TITLE') }}
        </span>
        <span class="block text-xs text-n-slate-11">
          {{
            enabled
              ? t('AI_TOOLS_SETTINGS.DEBUG_SETTINGS.ON_HINT')
              : t('AI_TOOLS_SETTINGS.DEBUG_SETTINGS.OFF_HINT')
          }}
        </span>
      </span>
    </label>
  </div>
</template>
