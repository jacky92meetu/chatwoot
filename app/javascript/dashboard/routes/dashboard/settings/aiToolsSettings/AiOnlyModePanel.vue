<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsAiHandoffAPI } from 'dashboard/api/aiToolsSettings';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();

const aiOnly = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsAiHandoffAPI.getSettings();
    aiOnly.value = !!data.ai_only_mode;
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const toggle = async value => {
  const next = !!value;
  aiOnly.value = next;
  isSaving.value = true;
  try {
    const { data } = await aiToolsAiHandoffAPI.updateSettings(next);
    aiOnly.value = !!data.ai_only_mode;
    useAlert(t('AI_TOOLS_SETTINGS.AI_ONLY.SAVED'));
  } catch (error) {
    aiOnly.value = !next;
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
    <div class="flex items-start justify-between gap-4">
      <div>
        <span class="block mb-1 text-sm font-medium text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.AI_ONLY.TITLE') }}
        </span>
        <span class="block text-xs text-n-slate-11">
          {{
            aiOnly
              ? t('AI_TOOLS_SETTINGS.AI_ONLY.ON_HINT')
              : t('AI_TOOLS_SETTINGS.AI_ONLY.OFF_HINT')
          }}
        </span>
      </div>
      <Switch
        :model-value="aiOnly"
        :disabled="isLoading || isSaving"
        @update:model-value="toggle"
      />
    </div>
  </div>
</template>
