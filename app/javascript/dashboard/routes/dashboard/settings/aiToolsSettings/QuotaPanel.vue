<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import {
  aiToolsLimitsAPI,
  aiToolsRagRunsAPI,
  aiToolsSpokeConfigsAPI,
} from 'dashboard/api/aiToolsSettings';
import { AI_USAGE_CHANGED } from './usageEvents';

const props = defineProps({
  keys: { type: Array, required: true },
  showDescribe: { type: Boolean, default: false },
  showAiUsage: { type: Boolean, default: true },
  showRagUsage: { type: Boolean, default: false },
});
const { t } = useI18n();
const limits = ref([]);
const aiUsage = ref(null);
const showSpokeCharge = computed(
  () =>
    props.showAiUsage &&
    props.showDescribe &&
    Number(aiUsage.value?.charges?.spoke_describe) > 0
);
const ragUsage = ref(null);
const reindexDaily = ref(null);
const isLoading = ref(true);
const describe = ref(null);

const fallbackLabel = key => {
  switch (key) {
    case 'spokes':
      return t('AI_TOOLS_SETTINGS.LIMITS.KEYS.spokes');
    case 'rag_sources':
      return t('AI_TOOLS_SETTINGS.LIMITS.KEYS.rag_sources');
    case 'rag_pages':
      return t('AI_TOOLS_SETTINGS.LIMITS.KEYS.rag_pages');
    case 'keyword_rules':
      return t('AI_TOOLS_SETTINGS.LIMITS.KEYS.keyword_rules');
    case 'ai_replies_month':
      return t('AI_TOOLS_SETTINGS.LIMITS.KEYS.ai_replies_month');
    default:
      return key;
  }
};

const visible = computed(() => {
  const matched = limits.value.filter(
    limit => props.keys.includes(limit.key) && !limit.unlimited
  );
  if (matched.length || !isLoading.value) return matched;

  return props.keys.map(key => ({
    key,
    label: fallbackLabel(key),
    used: 0,
    limit: 0,
    remaining: null,
    loading: true,
  }));
});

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
const usedLabel = limit => {
  if (isCredit(limit)) {
    return t('AI_TOOLS_SETTINGS.LIMITS.CREDIT_BALANCE_VALUE', {
      count: limit.remaining || 0,
    });
  }
  if (limit.loading) return `${limit.used || 0} / —`;
  return `${limit.used} / ${limit.limit}`;
};

const loadLimits = async silent => {
  try {
    const { data } = await aiToolsLimitsAPI.get();
    limits.value = data.limits || [];
    aiUsage.value = data.ai_usage || null;
  } catch {
    if (!silent) {
      limits.value = [];
      aiUsage.value = null;
    }
  }
};

const loadDescribe = async silent => {
  try {
    const { data } = await aiToolsSpokeConfigsAPI.describeStatus();
    describe.value = data;
  } catch {
    if (!silent) describe.value = null;
  }
};

const loadRagUsage = async silent => {
  try {
    const { data } = await aiToolsRagRunsAPI.get();
    ragUsage.value = data.reindex_quota || {};
    reindexDaily.value = data.daily_limit || null;
  } catch {
    if (!silent) {
      ragUsage.value = null;
      reindexDaily.value = null;
    }
  }
};

const load = async ({ silent = false } = {}) => {
  if (!silent) isLoading.value = true;
  const tasks = [loadLimits(silent)];
  if (props.showDescribe) tasks.push(loadDescribe(silent));
  if (props.showRagUsage) tasks.push(loadRagUsage(silent));
  await Promise.all(tasks);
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
    v-if="
      visible.length ||
      describeDaily ||
      showSpokeCharge ||
      showRagUsage ||
      (showDescribe && isLoading)
    "
    class="p-4 mb-4 border rounded-xl border-n-weak"
  >
    <p class="mb-2 text-sm font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.LIMITS.USAGE_TITLE') }}
    </p>
    <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
      <div v-for="limit in visible" :key="limit.key">
        <div class="flex items-center justify-between text-xs text-n-slate-11">
          <span>{{ limit.label }}</span>
          <span>{{ usedLabel(limit) }}</span>
        </div>
        <div
          v-if="limit.limit || limit.loading"
          class="w-full h-2 mt-1 rounded bg-n-alpha-2"
          role="progressbar"
          :aria-valuenow="limit.used || 0"
          :aria-valuemax="limit.limit || 0"
        >
          <div
            class="h-2 rounded transition-all duration-700 ease-out"
            :class="limit.remaining === 0 ? 'bg-n-ruby-9' : 'bg-n-brand'"
            :style="{ width: `${percent(limit)}%` }"
          />
        </div>
        <p
          v-if="limit.remaining === 0"
          class="mt-1 mb-0 text-xs text-n-ruby-11"
        >
          {{ t('AI_TOOLS_SETTINGS.LIMITS.REACHED', { label: limit.label }) }}
        </p>
      </div>
      <div v-if="describeDaily">
        <div class="flex items-center justify-between text-xs text-n-slate-11">
          <span>{{ t('AI_TOOLS_SETTINGS.LIMITS.SPOKE_AI_GENERATE') }}</span>
          <span>{{ describeLabel }}</span>
        </div>
        <div
          v-if="describeDaily.limit"
          class="w-full h-2 mt-1 rounded bg-n-alpha-2"
        >
          <div
            class="h-2 rounded transition-all duration-700 ease-out"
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
          {{ t('AI_TOOLS_SETTINGS.LIMITS.SPOKE_AI_GENERATE_HINT') }}
        </p>
      </div>
      <div v-if="showRagUsage && (reindexDaily?.limit > 0 || isLoading)">
        <div class="flex items-center justify-between text-xs text-n-slate-11">
          <span>{{ t('AI_TOOLS_SETTINGS.LIMITS.REINDEX_RUNS') }}</span>
          <span>{{
            reindexDaily?.limit > 0
              ? `${reindexDaily.used} / ${reindexDaily.limit}`
              : '0 / —'
          }}</span>
        </div>
        <div class="w-full h-2 mt-1 rounded bg-n-alpha-2">
          <div
            class="h-2 rounded transition-all duration-700 ease-out"
            :class="reindexDaily?.reached ? 'bg-n-ruby-9' : 'bg-n-brand'"
            :style="{ width: `${percent(reindexDaily || {})}%` }"
          />
        </div>
        <p class="mt-1 mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.LIMITS.REINDEX_RUNS_HINT') }}
        </p>
      </div>
    </div>
    <div
      v-if="showRagUsage && (isLoading || (ragUsage && !ragUsage.free))"
      class="pt-3 mt-3 text-xs border-t border-n-slate-3 text-n-slate-11"
    >
      <div class="flex items-center justify-between text-n-slate-12">
        <span>{{ t('AI_TOOLS_SETTINGS.LIMITS.RAG_CREDITS_CHARGED') }}</span>
        <span class="font-medium">{{ ragUsage?.credits_used || 0 }}</span>
      </div>
      <p v-if="ragUsage" class="mt-1 mb-0">
        {{
          ragUsage.free
            ? t('AI_TOOLS_SETTINGS.LIMITS.RAG_FREE')
            : t('AI_TOOLS_SETTINGS.LIMITS.RAG_CYCLE_USAGE', {
                credits: ragUsage.credits_used || 0,
                tokens: ragUsage.tokens_used || 0,
                pending: ragUsage.pending_tokens || 0,
                per:
                  ragUsage.tokens_per_credit ||
                  ragUsage.default_tokens_per_credit ||
                  '',
              })
        }}
      </p>
      <p v-if="ragUsage?.paused" class="mt-1 mb-0 text-n-amber-11">
        {{
          t('AI_TOOLS_SETTINGS.RAG.PANEL.REINDEX_PAUSED', {
            pages: ragUsage.pending_pages || 0,
            chunks: ragUsage.pending_chunks || 0,
          })
        }}
      </p>
    </div>
    <div
      v-if="showSpokeCharge"
      class="pt-3 mt-3 text-xs border-t border-n-slate-3 text-n-slate-11"
    >
      <div class="flex items-center justify-between text-n-slate-12">
        <span>{{ t('AI_TOOLS_SETTINGS.LIMITS.SPOKE_AI_GENERATE_USAGE') }}</span>
        <span class="font-medium">
          {{ aiUsage.action_credits?.spoke_describe || 0 }}
        </span>
      </div>
    </div>
  </div>
</template>
