<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nPiiSettingsAPI } from 'dashboard/api/n8nSettings';

const { t } = useI18n();
const enabled = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nPiiSettingsAPI.getSettings();
    enabled.value = !!data.pii_guard_enabled;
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
    const { data } = await n8nPiiSettingsAPI.updateSettings({
      pii_guard_enabled: next,
    });
    enabled.value = !!data.pii_guard_enabled;
    useAlert(t('N8N_SETTINGS.PII_GUARD.SAVED'));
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
          {{ t('N8N_SETTINGS.PII_GUARD.TITLE') }}
        </span>
        <span class="block text-xs text-n-slate-11">
          {{
            enabled
              ? t('N8N_SETTINGS.PII_GUARD.ON_HINT')
              : t('N8N_SETTINGS.PII_GUARD.OFF_HINT')
          }}
        </span>
      </span>
    </label>
  </div>
</template>