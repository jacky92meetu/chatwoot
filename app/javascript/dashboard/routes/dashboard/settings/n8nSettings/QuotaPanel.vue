<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { n8nLimitsAPI, n8nSpokeConfigsAPI } from 'dashboard/api/n8nSettings';
import { AI_USAGE_CHANGED } from './usageEvents';

const props = defineProps({
  keys: { type: Array, required: true },
  showDescribe: { type: Boolean, default: false },
});
const { t } = useI18n();
const limits = ref([]);
const isLoading = ref(false);
const describe = ref(null);

const visible = computed(() =>
  limits.value.filter(
    limit => props.keys.includes(limit.key) && !limit.unlimited
  )
);

const describeDaily = computed(() =>
  props.showDescribe && describe.value?.spoke_ai_describe_enabled
    ? describe.value.spoke_ai_describe_daily
    : null
);

const describeLabel = computed(() => {
  const daily = describeDaily.value;
  return daily?.limit
    ? `${daily.used} / ${daily.limit}`
    : `${daily?.used || 0}`;
});

const percent = limit => {
  if (!limit.limit) return 0;
  return Math.min(100, Math.round((limit.used / limit.limit) * 100));
};

const isCredit = limit => limit.mode === 'credit';
const usedLabel = limit =>
  isCredit(limit)
    ? t('N8N_SETTINGS.LIMITS.CREDITS_REMAINING', { count: limit.remaining })
    : `${limit.used} / ${limit.limit}`;

const load = async ({ silent = false } = {}) => {
  if (!silent) isLoading.value = true;
  try {
    const { data } = await n8nLimitsAPI.get();
    limits.value = data.limits || [];
  } catch {
    if (!silent) limits.value = [];
  }
  if (props.showDescribe) {
    try {
      const { data } = await n8nSpokeConfigsAPI.describeStatus();
      describe.value = data;
    } catch {
      if (!silent) describe.value = null;
    }
  }
  if (!silent) isLoading.value = false;
};

const refresh = () => load({ silent: true });
const { startRefetching } = useLiveRefresh(refresh, 10000);
useEmitter(AI_USAGE_CHANGED, refresh);

defineExpose({ refresh });

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <div
    v-if="!isLoading && (visible.length || describeDaily)"
    class="p-4 mb-4 border rounded-xl border-n-weak"
  >
    <p class="mb-2 text-sm font-medium text-n-slate-12">
      {{ t('N8N_SETTINGS.LIMITS.USAGE_TITLE') }}
    </p>
    <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
      <div v-for="limit in visible" :key="limit.key">
        <div class="flex items-center justify-between text-xs text-n-slate-11">
          <span>{{ limit.label }}</span>
          <span>{{ usedLabel(limit) }}</span>
        </div>
        <div v-if="limit.limit" class="w-full h-2 mt-1 rounded bg-n-alpha-2">
          <div
            class="h-2 rounded"
            :class="limit.remaining === 0 ? 'bg-n-ruby-9' : 'bg-n-brand'"
            :style="{ width: `${percent(limit)}%` }"
          />
        </div>
        <p
          v-if="limit.remaining === 0"
          class="mt-1 mb-0 text-xs text-n-ruby-11"
        >
          {{ t('N8N_SETTINGS.LIMITS.REACHED', { label: limit.label }) }}
        </p>
      </div>
      <div v-if="describeDaily">
        <div class="flex items-center justify-between text-xs text-n-slate-11">
          <span>{{ t('N8N_SETTINGS.LIMITS.SPOKE_AI_GENERATE') }}</span>
          <span>{{ describeLabel }}</span>
        </div>
        <div
          v-if="describeDaily.limit"
          class="w-full h-2 mt-1 rounded bg-n-alpha-2"
        >
          <div
            class="h-2 rounded"
            :class="describeDaily.reached ? 'bg-n-ruby-9' : 'bg-n-brand'"
            :style="{
              width: `${Math.min(
                100,
                Math.round((describeDaily.used / describeDaily.limit) * 100)
              )}%`,
            }"
          />
        </div>
        <p class="mt-1 mb-0 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.LIMITS.SPOKE_AI_GENERATE_HINT') }}
        </p>
      </div>
    </div>
  </div>
</template>
