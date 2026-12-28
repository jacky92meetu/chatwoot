<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { aiToolsAiUsageAPI } from 'dashboard/api/aiToolsSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import AiUsageSummary from './AiUsageSummary.vue';

const props = defineProps({
  feature: { type: String, default: '' },
  showWhenEmpty: { type: Boolean, default: false },
  showTable: { type: Boolean, default: true },
  showDateFilter: { type: Boolean, default: false },
});

const { t } = useI18n();
const formatDate = date =>
  `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
const rangeForPreset = preset => {
  const now = new Date();
  const year = now.getFullYear();
  const month = now.getMonth();
  switch (preset) {
    case 'today':
      return { start: formatDate(now), end: formatDate(now) };
    case 'last_7_days':
      return {
        start: formatDate(new Date(year, month, now.getDate() - 6)),
        end: formatDate(now),
      };
    case 'last_30_days':
      return {
        start: formatDate(new Date(year, month, now.getDate() - 29)),
        end: formatDate(now),
      };
    case 'last_month':
      return {
        start: formatDate(new Date(year, month - 1, 1)),
        end: formatDate(new Date(year, month, 0)),
      };
    case 'this_year':
      return {
        start: formatDate(new Date(year, 0, 1)),
        end: formatDate(new Date(year, 11, 31)),
      };
    case 'this_month':
    default:
      return {
        start: formatDate(new Date(year, month, 1)),
        end: formatDate(new Date(year, month + 1, 0)),
      };
  }
};

// The server defaults to the active billing cycle when no dates are sent.
const preset = ref('current_cycle');
const startDate = ref('');
const endDate = ref('');
const usage = ref(null);

const load = async () => {
  try {
    const params =
      preset.value === 'current_cycle'
        ? undefined
        : { start_date: startDate.value, end_date: endDate.value };
    const { data } = await aiToolsAiUsageAPI.getSettings(params);
    usage.value = data || null;
    if (preset.value === 'current_cycle') {
      startDate.value = data?.period_start_on || '';
      endDate.value = data?.period_end_on || '';
    }
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  }
};

const applyPreset = () => {
  if (preset.value === 'custom') return;
  if (preset.value !== 'current_cycle') {
    const range = rangeForPreset(preset.value);
    startDate.value = range.start;
    endDate.value = range.end;
  }
  load();
};

const onStartChange = () => {
  preset.value = 'custom';
  if (startDate.value > endDate.value) endDate.value = startDate.value;
  load();
};
const onEndChange = () => {
  preset.value = 'custom';
  if (endDate.value < startDate.value) startDate.value = endDate.value;
  load();
};

const { startRefetching } = useLiveRefresh(load, 15000);
useEmitter(AI_USAGE_CHANGED, load);

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <div>
    <div v-if="showDateFilter" class="mb-3">
      <div class="flex flex-wrap items-end gap-3">
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESET') }}
          <select
            v-model="preset"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            @change="applyPreset"
          >
            <option value="current_cycle">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.CURRENT_CYCLE') }}
            </option>
            <option value="today">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.TODAY') }}
            </option>
            <option value="last_7_days">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.LAST_7_DAYS') }}
            </option>
            <option value="last_30_days">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.LAST_30_DAYS') }}
            </option>
            <option value="this_month">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.THIS_MONTH') }}
            </option>
            <option value="last_month">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.LAST_MONTH') }}
            </option>
            <option value="this_year">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.THIS_YEAR') }}
            </option>
            <option value="custom">
              {{ t('AI_TOOLS_SETTINGS.AI_USAGE.PRESETS.CUSTOM') }}
            </option>
          </select>
        </label>
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.AI_USAGE.START_DATE') }}
          <input
            v-model="startDate"
            type="date"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            @change="onStartChange"
          />
        </label>
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.AI_USAGE.END_DATE') }}
          <input
            v-model="endDate"
            type="date"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            @change="onEndChange"
          />
        </label>
      </div>
    </div>
    <AiUsageSummary
      :usage="usage"
      :feature="feature"
      :show-when-empty="showWhenEmpty"
      :show-table="showTable"
      :show-limits="showDateFilter"
    >
      <template #default="slotProps">
        <slot v-bind="slotProps" />
      </template>
    </AiUsageSummary>
  </div>
</template>
