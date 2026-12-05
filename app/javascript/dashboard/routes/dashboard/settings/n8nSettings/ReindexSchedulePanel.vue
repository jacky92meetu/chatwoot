<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nReindexScheduleAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const schedule = ref('off');
const options = ref(['off', 'hourly', 'daily', 'weekly', 'monthly']);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const apply = data => {
  schedule.value = data.reindex_schedule;
  options.value = data.options;
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nReindexScheduleAPI.getSettings();
    apply(data);
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nReindexScheduleAPI.updateSettings({
      reindex_schedule: schedule.value,
    });
    apply(data);
    useAlert(t('N8N_SETTINGS.REINDEX_SCHEDULE.SAVED'));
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
      {{ t('N8N_SETTINGS.REINDEX_SCHEDULE.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.REINDEX_SCHEDULE.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.REINDEX_SCHEDULE.FREQUENCY') }}
        <div class="relative">
          <select
            v-model="schedule"
            class="appearance-none w-48 pl-3 py-2 pr-9 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          >
            <option v-for="option in options" :key="option" :value="option">
              {{ t(`N8N_SETTINGS.REINDEX_SCHEDULE.OPTIONS.${option}`) }}
            </option>
          </select>
          <span
            class="absolute inset-y-0 my-auto pointer-events-none right-3 i-lucide-chevron-down size-4 text-n-slate-11"
          />
        </div>
      </label>
      <Button
        sm
        :label="t('N8N_SETTINGS.REINDEX_SCHEDULE.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
  </div>
</template>
