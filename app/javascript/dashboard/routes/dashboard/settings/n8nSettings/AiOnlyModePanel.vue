<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nAiHandoffAPI } from 'dashboard/api/n8nSettings';

const { t } = useI18n();

const aiOnly = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nAiHandoffAPI.getSettings();
    aiOnly.value = !!data.ai_only_mode;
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
    const { data } = await n8nAiHandoffAPI.updateSettings(next);
    aiOnly.value = !!data.ai_only_mode;
    useAlert(t('N8N_SETTINGS.AI_ONLY.SAVED'));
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
    <label class="flex items-start gap-3 cursor-pointer">
      <input
        type="checkbox"
        class="mt-1 !mb-0"
        :checked="aiOnly"
        :disabled="isLoading || isSaving"
        @change="toggle"
      />
      <span>
        <span class="block mb-1 text-sm font-medium text-n-slate-12">
          {{ t('N8N_SETTINGS.AI_ONLY.TITLE') }}
        </span>
        <span class="block text-xs text-n-slate-11">
          {{
            aiOnly
              ? t('N8N_SETTINGS.AI_ONLY.ON_HINT')
              : t('N8N_SETTINGS.AI_ONLY.OFF_HINT')
          }}
        </span>
      </span>
    </label>
  </div>
</template>
