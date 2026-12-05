<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nReindexCooldownAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const minutes = ref(5);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nReindexCooldownAPI.getSettings();
    minutes.value = data.reindex_cooldown_minutes;
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nReindexCooldownAPI.updateSettings({
      reindex_cooldown_minutes: minutes.value === '' ? 5 : minutes.value,
    });
    minutes.value = data.reindex_cooldown_minutes;
    useAlert(t('N8N_SETTINGS.REINDEX_COOLDOWN.SAVED'));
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
      {{ t('N8N_SETTINGS.REINDEX_COOLDOWN.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.REINDEX_COOLDOWN.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.REINDEX_COOLDOWN.MINUTES') }}
        <input
          v-model.number="minutes"
          type="number"
          min="0"
          max="1440"
          step="1"
          class="!mb-0 w-32"
        />
      </label>
      <Button
        sm
        :label="t('N8N_SETTINGS.REINDEX_COOLDOWN.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
  </div>
</template>
