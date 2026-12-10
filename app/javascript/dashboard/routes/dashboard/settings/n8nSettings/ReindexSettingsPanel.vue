<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useCountdown } from 'dashboard/composables/useCountdown';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import {
  n8nReindexScheduleAPI,
  n8nReindexCooldownAPI,
} from 'dashboard/api/n8nSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const schedule = ref('off');
const options = ref(['off', 'hourly', 'daily', 'weekly', 'monthly']);
const minutes = ref(5);
const maxRuns = ref(0);
const daily = ref({});
const isLoading = ref(false);
const isSaving = ref(false);

const dailySeconds = computed(() => daily.value.seconds_until_available || 0);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const applySchedule = data => {
  schedule.value = data.reindex_schedule;
  options.value = data.options;
};

const load = async ({ usageOnly = false } = {}) => {
  if (!usageOnly) isLoading.value = true;
  try {
    if (usageOnly) {
      const cooldownResponse = await n8nReindexCooldownAPI.getSettings();
      daily.value = cooldownResponse.data.reindex_daily || {};
      return;
    }
    const [scheduleResponse, cooldownResponse] = await Promise.all([
      n8nReindexScheduleAPI.getSettings(),
      n8nReindexCooldownAPI.getSettings(),
    ]);
    applySchedule(scheduleResponse.data);
    minutes.value = cooldownResponse.data.reindex_cooldown_minutes;
    maxRuns.value = cooldownResponse.data.reindex_max_runs_per_day;
    daily.value = cooldownResponse.data.reindex_daily || {};
  } catch (error) {
    if (!usageOnly) useAlert(apiError(error));
  } finally {
    if (!usageOnly) isLoading.value = false;
  }
};

const dailyCountdown = useCountdown(dailySeconds, () =>
  load({ usageOnly: true })
);

const save = async () => {
  isSaving.value = true;
  try {
    const [scheduleResponse, cooldownResponse] = await Promise.all([
      n8nReindexScheduleAPI.updateSettings({
        reindex_schedule: schedule.value,
      }),
      n8nReindexCooldownAPI.updateSettings({
        reindex_cooldown_minutes: minutes.value === '' ? 5 : minutes.value,
        reindex_max_runs_per_day: maxRuns.value === '' ? 0 : maxRuns.value,
      }),
    ]);
    applySchedule(scheduleResponse.data);
    minutes.value = cooldownResponse.data.reindex_cooldown_minutes;
    maxRuns.value = cooldownResponse.data.reindex_max_runs_per_day;
    daily.value = cooldownResponse.data.reindex_daily || {};
    useAlert(t('N8N_SETTINGS.REINDEX_SETTINGS.SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

const refreshUsage = () => load({ usageOnly: true });
const { startRefetching } = useLiveRefresh(refreshUsage, 15000);
useEmitter(AI_USAGE_CHANGED, refreshUsage);

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <div
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    :class="{ 'opacity-60': isLoading }"
  >
    <h3 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('N8N_SETTINGS.REINDEX_SETTINGS.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.REINDEX_SETTINGS.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.REINDEX_SCHEDULE.FREQUENCY') }}
        <div class="relative">
          <select
            v-model="schedule"
            class="appearance-none bg-none w-48 pl-3 py-2 pr-9 !mb-0 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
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
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.REINDEX_COOLDOWN.MINUTES') }}
        <input
          v-model.number="minutes"
          type="number"
          min="0"
          max="1440"
          step="1"
          class="!mb-0 w-40"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.REINDEX_COOLDOWN.MAX_RUNS') }}
        <input
          v-model.number="maxRuns"
          type="number"
          min="0"
          max="1000"
          step="1"
          class="!mb-0 w-40"
        />
      </label>
      <Button
        sm
        :label="t('N8N_SETTINGS.REINDEX_SETTINGS.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
    <p
      v-if="daily.limit > 0"
      class="mt-2 mb-0 text-xs"
      :class="daily.reached ? 'text-n-amber-11' : 'text-n-slate-11'"
    >
      {{
        t('N8N_SETTINGS.REINDEX_COOLDOWN.DAILY_REMAINING', {
          remaining: Math.max(daily.limit - daily.used, 0),
          limit: daily.limit,
        })
      }}
      <template v-if="daily.reached && dailyCountdown.active.value">
        {{
          t('N8N_SETTINGS.REINDEX_COOLDOWN.NEXT_REINDEX_IN', {
            time: dailyCountdown.text.value,
          })
        }}
      </template>
    </p>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.REINDEX_COOLDOWN.DESCRIPTION') }}
    </p>
  </div>
</template>
