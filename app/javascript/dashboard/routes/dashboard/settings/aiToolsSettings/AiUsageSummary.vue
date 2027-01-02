<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { formatProviderCost } from './providerCost';

const props = defineProps({
  usage: { type: Object, default: null },
  feature: { type: String, default: '' },
  showWhenEmpty: { type: Boolean, default: false },
  showTable: { type: Boolean, default: true },
  // Package mode, rolling 24h limits and RAG credit progress (Super Admin AI Hub).
  showLimits: { type: Boolean, default: false },
});

const { t } = useI18n();

const DAILY_LIMIT_KEYS = {
  rag: 'rag_reindex_daily',
  gap_analysis: 'gap_analysis_daily',
  playground: 'playground_daily',
  spoke_describe: 'spoke_describe_daily',
  reply_suggestion: 'reply_suggestion_daily',
};

const GLOBAL_FEATURES = [
  'replies',
  'rag',
  'gap_analysis',
  'gap_approve',
  'gap_tests',
  'playground',
  'spoke_describe',
  'reply_suggestion',
  'vision',
];
const GAP_FEATURES = ['gap_analysis', 'gap_approve', 'gap_tests'];

const featureKeys = computed(() => {
  if (!props.feature) return GLOBAL_FEATURES;
  if (props.feature === 'gap') return GAP_FEATURES;
  return [props.feature];
});

const usageLabel = (key, data) => {
  const count = Number(data?.tokens ?? data?.count ?? 0);
  const metricKey =
    {
      replies: 'responses',
      rag: 'tokens',
      gap_analysis: 'suggestions',
      gap_approve: 'approvals',
      gap_tests: 'tests',
      playground: 'runs',
      spoke_describe: 'runs',
      reply_suggestion: 'runs',
      vision: 'calls',
    }[key] || 'runs';
  return t(`AI_TOOLS_SETTINGS.AI_USAGE.METRICS.${metricKey}`, {
    count: count.toLocaleString(),
  });
};

const dailyLimit = key => {
  const daily = props.usage?.[DAILY_LIMIT_KEYS[key]];
  if (!daily) return { text: '—' };
  if (!(daily.limit > 0)) {
    return { text: t('AI_TOOLS_SETTINGS.AI_USAGE.DAILY_NO_LIMIT') };
  }
  let text = t('AI_TOOLS_SETTINGS.AI_USAGE.DAILY_VALUE', {
    used: daily.used,
    limit: daily.limit,
  });
  if (daily.reached && daily.seconds_until_available) {
    text += ` · ${t('AI_TOOLS_SETTINGS.AI_USAGE.DAILY_NEXT', {
      minutes: Math.ceil(daily.seconds_until_available / 60),
    })}`;
  }
  return { text, reached: daily.reached };
};

const nextRagCredit = computed(() => {
  const next = props.usage?.rag_next_credit;
  if (!props.showLimits || !next || next.free) return '';
  return t('AI_TOOLS_SETTINGS.AI_USAGE.RAG_NEXT_CREDIT', {
    pending: Number(next.pending_tokens || 0).toLocaleString(),
    perCredit: Number(next.tokens_per_credit || 0).toLocaleString(),
  });
});

const rows = computed(() =>
  featureKeys.value.map(key => {
    const data = props.usage?.features?.[key] || {};
    return {
      key,
      label: t(`AI_TOOLS_SETTINGS.AI_USAGE.FEATURES.${key}`),
      usage: usageLabel(key, data),
      credits: Number(data.credits || 0),
      cost: data.cost_usd,
    };
  })
);

const visibleRows = computed(() => {
  if (!props.feature) return rows.value;
  return rows.value.filter(
    row =>
      row.credits > 0 ||
      Number(row.cost || 0) > 0 ||
      Number(
        props.usage?.features?.[row.key]?.tokens ??
          props.usage?.features?.[row.key]?.count ??
          0
      ) > 0
  );
});

const showCost = computed(() =>
  visibleRows.value.some(row => row.cost !== undefined && row.cost !== null)
);

const totalCredits = computed(() =>
  visibleRows.value.reduce((total, row) => total + row.credits, 0)
);

const dailyMeter = computed(() => {
  const daily = props.usage?.playground_daily;
  if (props.feature !== 'playground' || !(daily?.limit > 0)) return null;
  return {
    ...daily,
    percent: Math.min(100, Math.round((daily.used / daily.limit) * 100)),
  };
});

// A feature page with no credits charged (free) has no credits column.
const showCredits = computed(() => !props.feature || totalCredits.value > 0);

// A single-feature page already names the feature, so its label and usage columns are redundant.
const hideLabels = computed(
  () => !!props.feature && visibleRows.value.length <= 1
);

const hasTableColumns = computed(
  () =>
    !hideLabels.value || showCredits.value || showCost.value || props.showLimits
);

const totalCost = computed(() =>
  visibleRows.value.reduce((total, row) => total + Number(row.cost || 0), 0)
);

const title = computed(() =>
  props.feature
    ? t('AI_TOOLS_SETTINGS.AI_USAGE.SETTING_TITLE')
    : t('AI_TOOLS_SETTINGS.AI_USAGE.TITLE')
);
</script>

<template>
  <div
    v-if="
      (showTable && usage && visibleRows.length) || showWhenEmpty || dailyMeter
    "
    class="p-4 mb-4 border rounded-xl border-n-weak"
  >
    <p
      v-if="showTable && usage && visibleRows.length"
      class="mb-2 text-sm font-medium text-n-slate-12"
    >
      {{ title }}
    </p>
    <div v-if="dailyMeter" class="mb-3 text-xs text-n-slate-11">
      <div class="flex items-center justify-between gap-2">
        <span>{{ t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.METER_LABEL') }}</span>
        <span :class="dailyMeter.reached ? 'text-n-amber-11' : ''">
          {{ dailyMeter.used }} / {{ dailyMeter.limit }}
        </span>
      </div>
      <div
        class="w-full h-2 mt-1 rounded bg-n-alpha-2"
        role="progressbar"
        :aria-valuenow="dailyMeter.used"
        :aria-valuemax="dailyMeter.limit"
      >
        <div
          class="h-2 transition-all duration-500 rounded"
          :class="dailyMeter.reached ? 'bg-n-ruby-9' : 'bg-n-brand'"
          :style="{ width: `${dailyMeter.percent}%` }"
        />
      </div>
      <p class="mt-1 mb-0">
        {{ t('AI_TOOLS_SETTINGS.PLAYGROUND_LIMIT.METER_HINT') }}
      </p>
    </div>
    <slot :usage="usage" />
    <div
      v-if="showTable && usage && visibleRows.length"
      class="text-xs text-n-slate-11"
    >
      <div v-if="!feature" class="mt-1">
        <template v-if="showLimits && usage.mode">
          {{
            usage.mode === 'credit'
              ? t('AI_TOOLS_SETTINGS.AI_USAGE.PACKAGE_MODE_CREDIT')
              : t('AI_TOOLS_SETTINGS.AI_USAGE.PACKAGE_MODE_CYCLE')
          }}
          ·
        </template>
        <template
          v-if="
            usage.credits_limit !== null &&
            usage.credits_limit !== undefined &&
            !usage.credits_unlimited
          "
        >
          {{
            t('AI_TOOLS_SETTINGS.AI_USAGE.CREDITS_USED', {
              used: (usage.credits_charged || 0).toLocaleString(),
              limit: Number(usage.credits_limit).toLocaleString(),
            })
          }}
        </template>
        <template v-else>
          {{
            t('AI_TOOLS_SETTINGS.AI_USAGE.CREDITS', {
              credits: (usage.credits_charged || 0).toLocaleString(),
            })
          }}
          <template
            v-if="
              !usage.credits_unlimited &&
              usage.credits_remaining !== null &&
              usage.credits_remaining !== undefined
            "
          >
            ·
            {{
              t('AI_TOOLS_SETTINGS.LIMITS.CREDIT_BALANCE_VALUE', {
                count: usage.credits_remaining,
              })
            }}
          </template>
        </template>
      </div>
      <div v-if="hasTableColumns" class="mt-2 overflow-x-auto">
        <table class="w-full text-left">
          <thead>
            <tr>
              <th v-if="!hideLabels" class="pb-1 font-medium">
                {{ t('AI_TOOLS_SETTINGS.AI_USAGE.TABLE.FEATURE') }}
              </th>
              <th v-if="!hideLabels" class="pb-1 font-medium">
                {{ t('AI_TOOLS_SETTINGS.AI_USAGE.TABLE.USAGE') }}
              </th>
              <th v-if="showLimits" class="pb-1 font-medium">
                {{ t('AI_TOOLS_SETTINGS.AI_USAGE.TABLE.DAILY_LIMIT') }}
              </th>
              <th v-if="showCredits" class="pb-1 font-medium text-right">
                {{ t('AI_TOOLS_SETTINGS.AI_USAGE.TABLE.CREDITS') }}
              </th>
              <th v-if="showCost" class="pb-1 font-medium text-right">
                {{ t('AI_TOOLS_SETTINGS.AI_USAGE.TABLE.COST') }}
              </th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="row in visibleRows"
              :key="row.key"
              class="border-t border-n-slate-3"
            >
              <td v-if="!hideLabels" class="py-1">{{ row.label }}</td>
              <td v-if="!hideLabels" class="py-1">
                {{ row.usage }}
                <span v-if="row.key === 'rag' && nextRagCredit">
                  ({{ nextRagCredit }})
                </span>
              </td>
              <td
                v-if="showLimits"
                class="py-1"
                :class="dailyLimit(row.key).reached ? 'text-n-amber-11' : ''"
              >
                {{ dailyLimit(row.key).text }}
              </td>
              <td v-if="showCredits" class="py-1 text-right">
                {{ row.credits.toLocaleString() }}
              </td>
              <td v-if="showCost" class="py-1 text-right">
                {{
                  row.cost === undefined || row.cost === null
                    ? '—'
                    : t('AI_TOOLS_SETTINGS.AI_USAGE.COST_VALUE', {
                        cost: formatProviderCost(row.cost, usage.currency),
                      })
                }}
              </td>
            </tr>
            <tr
              v-if="!feature"
              class="font-medium border-t border-n-slate-3 text-n-slate-12"
            >
              <td class="pt-1" :colspan="showLimits ? 3 : 2">
                {{ t('AI_TOOLS_SETTINGS.AI_USAGE.TABLE.TOTAL') }}
              </td>
              <td class="pt-1 text-right">
                {{ totalCredits.toLocaleString() }}
              </td>
              <td v-if="showCost" class="pt-1 text-right">
                {{
                  t('AI_TOOLS_SETTINGS.AI_USAGE.COST_VALUE', {
                    cost: formatProviderCost(totalCost, usage.currency),
                  })
                }}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p v-if="showLimits" class="mt-2 mb-0">
        {{ t('AI_TOOLS_SETTINGS.AI_USAGE.DAILY_HINT') }}
      </p>
    </div>
  </div>
</template>
