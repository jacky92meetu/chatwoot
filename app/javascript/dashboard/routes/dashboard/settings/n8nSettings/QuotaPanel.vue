<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { n8nLimitsAPI } from 'dashboard/api/n8nSettings';

const props = defineProps({
  keys: { type: Array, required: true },
});
const { t } = useI18n();
const limits = ref([]);
const isLoading = ref(false);

const visible = computed(() =>
  limits.value.filter(
    limit => props.keys.includes(limit.key) && !limit.unlimited
  )
);

const percent = limit => {
  if (!limit.limit) return 0;
  return Math.min(100, Math.round((limit.used / limit.limit) * 100));
};

const isCredit = limit => limit.mode === 'credit';
const usedLabel = limit =>
  isCredit(limit)
    ? t('N8N_SETTINGS.LIMITS.CREDITS_REMAINING', { count: limit.remaining })
    : `${limit.used} / ${limit.limit}`;

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nLimitsAPI.get();
    limits.value = data.limits || [];
  } catch {
    limits.value = [];
  } finally {
    isLoading.value = false;
  }
};

onMounted(load);
</script>

<template>
  <div
    v-if="!isLoading && visible.length"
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
    </div>
  </div>
</template>
