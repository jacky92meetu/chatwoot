<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import ReportsAPI from 'dashboard/api/reports';
import ReportHeader from './components/ReportHeader.vue';
import ReportFilters from './components/ReportFilters.vue';
import BarChart from 'shared/components/charts/BarChart.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import { DATE_RANGE_TYPES } from 'dashboard/components/ui/DatePicker/helpers/DatePickerHelper';
import { GROUP_BY_FILTER } from './constants';

const { t } = useI18n();
const isLoading = ref(false);
const from = ref(0);
const to = ref(0);
const groupBy = ref(GROUP_BY_FILTER[1]);
const report = ref({
  mode: 'cycle',
  enabled: false,
  summary: {},
  series: [],
  periods: [],
  transactions: [],
});

const summary = computed(() => report.value.summary || {});
const series = computed(() => report.value.series || []);
const isCreditMode = computed(() => report.value.mode === 'credit');

const formatNumber = value => Number(value || 0).toLocaleString();
const formatDate = value =>
  value
    ? new Date(value).toLocaleDateString()
    : t('AI_USAGE_REPORTS.EMPTY_VALUE');
const formatDelta = value =>
  Number(value || 0) > 0 ? '+' + formatNumber(value) : formatNumber(value);

const currentLimitLabel = computed(() => {
  if (
    summary.value.cycle_limit === null ||
    summary.value.cycle_limit === undefined
  ) {
    return t('AI_USAGE_REPORTS.CARDS.UNLIMITED');
  }
  const remaining = Math.max(
    summary.value.cycle_limit - (summary.value.cycle_used || 0),
    0
  );
  return (
    formatNumber(remaining) + ' / ' + formatNumber(summary.value.cycle_limit)
  );
});

const ragValueLabel = computed(() => {
  if (summary.value.rag_reindex_paused) {
    return t('AI_USAGE_REPORTS.CARDS.RAG_PAUSED', {
      count: formatNumber(summary.value.rag_reindex_pending_pages),
    });
  }
  if (isCreditMode.value) {
    return t('AI_USAGE_REPORTS.CARDS.RAG_TOKENS_VALUE', {
      tokens: formatNumber(summary.value.rag_reindex_tokens_used),
      credits: formatNumber(summary.value.rag_reindex_credits_used),
    });
  }
  return t('AI_USAGE_REPORTS.CARDS.RAG_TOKENS_VALUE_CYCLE', {
    tokens: formatNumber(summary.value.rag_reindex_tokens_used),
  });
});

const summaryCards = computed(() => {
  const cards = [
    {
      key: 'replies',
      label: t('AI_USAGE_REPORTS.CARDS.AI_REPLIES'),
      value: formatNumber(summary.value.ai_replies),
    },
  ];

  if (isCreditMode.value) {
    cards.push(
      {
        key: 'used',
        label: t('AI_USAGE_REPORTS.CARDS.CREDITS_USED'),
        value: formatNumber(summary.value.credits_used),
      },
      {
        key: 'granted',
        label: t('AI_USAGE_REPORTS.CARDS.CREDITS_GRANTED'),
        value: formatNumber(summary.value.credits_granted),
      },
      {
        key: 'expired',
        label: t('AI_USAGE_REPORTS.CARDS.CREDITS_EXPIRED'),
        value: formatNumber(summary.value.credits_expired),
      },
      {
        key: 'balance',
        label: t('AI_USAGE_REPORTS.CARDS.CREDIT_BALANCE'),
        value: formatNumber(summary.value.credit_balance),
      }
    );
  } else {
    cards.push({
      key: 'charged',
      label: t('AI_USAGE_REPORTS.CARDS.CYCLE_CHARGED'),
      value: t('AI_USAGE_REPORTS.CARDS.CYCLE_CHARGED_VALUE', {
        total: formatNumber(summary.value.range_credits_used),
        reply_credits: formatNumber(summary.value.reply_credits_used),
        gap: formatNumber(summary.value.gap_fix_credits_used),
        actions: formatNumber(summary.value.action_credits_used),
      }),
    });
    cards.push({
      key: 'balance',
      label: t('AI_USAGE_REPORTS.CARDS.CYCLE_REMAINING'),
      value: currentLimitLabel.value,
    });
  }

  cards.push({
    key: 'gap_fix',
    label: t('AI_USAGE_REPORTS.CARDS.GAP_FIX_CREDITS'),
    value: formatNumber(summary.value.gap_fix_credits_used),
  });

  cards.push(
    {
      key: 'rag',
      label: t('AI_USAGE_REPORTS.CARDS.RAG_TOKENS'),
      value: ragValueLabel.value,
    },
    {
      key: 'reset',
      label: isCreditMode.value
        ? t('AI_USAGE_REPORTS.CARDS.NEXT_EXPIRY')
        : t('AI_USAGE_REPORTS.CARDS.NEXT_RESET'),
      value: formatDate(
        isCreditMode.value ? summary.value.expires_at : summary.value.reset_at
      ),
    }
  );

  return cards;
});

const breakdownRows = computed(() => {
  const data = summary.value;
  const credits = value => formatNumber(value || 0);
  return [
    {
      key: 'replies',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.REPLIES'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.RESPONSES', {
        count: formatNumber(data.ai_replies),
      }),
      credits: credits(data.reply_credits_used),
    },
    {
      key: 'rag',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.RAG'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.TOKENS', {
        count: formatNumber(data.rag_reindex_tokens_used),
      }),
      credits: credits(data.rag_reindex_credits_used),
    },
    {
      key: 'gap_analysis',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.GAP_ANALYSIS'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.SUGGESTIONS', {
        count: formatNumber(data.gap_analysis_count),
      }),
      credits: credits(data.gap_suggest_credits_used),
    },
    {
      key: 'gap_approve',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.GAP_APPROVE'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.APPROVALS', {
        count: formatNumber(data.gap_approve_count),
      }),
      credits: credits(data.gap_fix_credits_used),
    },
    {
      key: 'gap_tests',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.GAP_TESTS'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.TESTS', {
        count: formatNumber(data.gap_test_count),
      }),
      credits: credits(data.gap_test_credits_used),
    },
    {
      key: 'playground',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.PLAYGROUND'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.RUNS', {
        count: formatNumber(data.playground_runs),
      }),
      credits: credits(data.playground_credits_used),
    },
    {
      key: 'spoke_describe',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.SPOKE_DESCRIBE'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.RUNS', {
        count: formatNumber(data.spoke_runs),
      }),
      credits: credits(data.spoke_describe_credits_used),
    },
    {
      key: 'reply_suggestion',
      label: t('AI_USAGE_REPORTS.BREAKDOWN.FEATURES.REPLY_SUGGESTION'),
      usage: t('AI_USAGE_REPORTS.BREAKDOWN.METRICS.RUNS', {
        count: formatNumber(data.reply_suggestion_runs),
      }),
      credits: credits(data.reply_suggestion_credits_used),
    },
  ];
});

const totalCreditsUsed = computed(() =>
  formatNumber(summary.value.range_credits_used ?? summary.value.credits_used)
);

const chartData = computed(() => {
  const chartSeries = [
    {
      id: 'replies',
      label: t('AI_USAGE_REPORTS.CHART.REPLIES'),
      color: 'rgb(var(--blue-9))',
      data: series.value.map(item => item.replies),
    },
  ];

  const creditSeries = [
    ['rag_reindex_credits_used', 'RAG', 'teal'],
    ['gap_suggest_credits_used', 'GAP_ANALYSIS', 'iris'],
    ['gap_fix_credits_used', 'GAP_APPROVE', 'violet'],
    ['gap_test_credits_used', 'GAP_TESTS', 'ruby'],
    ['playground_credits_used', 'PLAYGROUND', 'slate'],
    ['spoke_describe_credits_used', 'SPOKE_DESCRIBE', 'gray'],
    ['reply_suggestion_credits_used', 'REPLY_SUGGESTION', 'blue'],
  ];
  creditSeries.forEach(([id, feature, color]) => {
    chartSeries.push({
      id,
      label: t(`AI_USAGE_REPORTS.BREAKDOWN.FEATURES.${feature}`),
      color: `rgb(var(--${color}-9))`,
      data: series.value.map(item => item[id] || 0),
    });
  });

  return {
    categories: series.value.map(item => item.date),
    series: chartSeries,
  };
});

// Tokens are orders of magnitude larger than reply/credit counts, so they get their own axis.
const ragChartData = computed(() => ({
  categories: series.value.map(item => item.date),
  series: [
    {
      id: 'rag_reindex_tokens',
      label: t('AI_USAGE_REPORTS.CHART.RAG_REINDEX_TOKENS'),
      color: 'rgb(var(--teal-9))',
      data: series.value.map(item => item.rag_reindex_tokens || 0),
    },
  ],
}));

const hasRagChartData = computed(() =>
  series.value.some(item => item.rag_reindex_tokens > 0)
);

const hasChartData = computed(() =>
  series.value.some(
    item =>
      item.replies > 0 ||
      item.rag_reindex_tokens > 0 ||
      item.rag_reindex_credits_used > 0 ||
      item.gap_fix_credits_used > 0 ||
      item.action_credits_used > 0 ||
      (isCreditMode.value &&
        (item.credits_used > 0 ||
          item.credits_granted > 0 ||
          item.credits_expired > 0 ||
          item.rag_reindex_credits_used > 0))
  )
);

const loadReport = async () => {
  isLoading.value = true;
  try {
    const { data } = await ReportsAPI.getAiUsage({
      from: from.value,
      to: to.value,
      groupBy: groupBy.value.period,
    });
    report.value = data;
  } catch {
    useAlert(t('AI_USAGE_REPORTS.LOAD_ERROR'));
  } finally {
    isLoading.value = false;
  }
};

const onFilterChange = ({
  from: nextFrom,
  to: nextTo,
  groupBy: nextGroupBy,
}) => {
  from.value = nextFrom;
  to.value = nextTo;
  if (nextGroupBy) groupBy.value = nextGroupBy;
  loadReport();
};
</script>

<template>
  <ReportHeader
    :header-title="t('AI_USAGE_REPORTS.HEADER')"
    :header-description="t('AI_USAGE_REPORTS.DESCRIPTION')"
  />
  <div class="flex flex-col gap-4 pb-6">
    <ReportFilters
      :show-entity-filter="false"
      :show-business-hours="false"
      :default-range-type="DATE_RANGE_TYPES.MONTH_TO_DATE"
      show-group-by
      @filter-change="onFilterChange"
    />

    <div v-if="isLoading" class="flex justify-center py-10">
      <Spinner />
    </div>

    <template v-else>
      <div class="grid grid-cols-1 gap-3 md:grid-cols-2 xl:grid-cols-3">
        <div
          v-for="card in summaryCards"
          :key="card.key"
          class="p-4 border rounded-xl border-n-weak bg-n-solid-1"
        >
          <p class="mb-1 text-xs text-n-slate-11">{{ card.label }}</p>
          <p class="mb-0 text-xl font-medium text-n-slate-12">
            {{ card.value }}
          </p>
        </div>
      </div>

      <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
        <p class="mb-3 text-sm font-medium text-n-slate-12">
          {{ t('AI_USAGE_REPORTS.BREAKDOWN.TITLE') }}
        </p>
        <div class="overflow-x-auto">
          <table class="w-full text-sm text-left">
            <thead class="text-xs text-n-slate-11">
              <tr>
                <th class="pb-2 font-medium">
                  {{ t('AI_USAGE_REPORTS.BREAKDOWN.FEATURE') }}
                </th>
                <th class="pb-2 font-medium">
                  {{ t('AI_USAGE_REPORTS.BREAKDOWN.USAGE') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('AI_USAGE_REPORTS.BREAKDOWN.CREDITS') }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="row in breakdownRows"
                :key="row.key"
                class="border-t border-n-weak"
              >
                <td class="py-2">{{ row.label }}</td>
                <td class="py-2 text-n-slate-11">{{ row.usage }}</td>
                <td class="py-2 text-right">{{ row.credits }}</td>
              </tr>
              <tr class="font-medium border-t border-n-weak text-n-slate-12">
                <td class="py-2" colspan="2">
                  {{ t('AI_USAGE_REPORTS.BREAKDOWN.TOTAL') }}
                </td>
                <td class="py-2 text-right">{{ totalCreditsUsed }}</td>
              </tr>
            </tbody>
          </table>
        </div>
        <p class="mt-2 mb-0 text-xs text-n-slate-11">
          {{ t('AI_USAGE_REPORTS.BREAKDOWN.HINT') }}
        </p>
      </div>

      <div
        v-if="hasChartData"
        class="p-4 border rounded-xl border-n-weak bg-n-solid-1"
      >
        <div class="flex items-center justify-between mb-3">
          <p class="mb-0 text-sm font-medium text-n-slate-12">
            {{ t('AI_USAGE_REPORTS.CHART.TITLE') }}
          </p>
          <span class="text-xs text-n-slate-11">{{
            report.mode === 'credit'
              ? t('AI_USAGE_REPORTS.MODE_CREDIT')
              : t('AI_USAGE_REPORTS.MODE_CYCLE')
          }}</span>
        </div>
        <BarChart
          :data="chartData"
          stacked
          :aria-label="t('AI_USAGE_REPORTS.CHART.ARIA')"
        />
      </div>

      <div
        v-if="hasRagChartData"
        class="p-4 border rounded-xl border-n-weak bg-n-solid-1"
      >
        <p class="mb-3 text-sm font-medium text-n-slate-12">
          {{ t('AI_USAGE_REPORTS.CHART.RAG_REINDEX_TOKENS') }}
        </p>
        <BarChart
          :data="ragChartData"
          :aria-label="t('AI_USAGE_REPORTS.CHART.RAG_REINDEX_TOKENS')"
        />
      </div>

      <div
        v-if="!isCreditMode && report.periods.length > 0"
        class="p-4 border rounded-xl border-n-weak bg-n-solid-1"
      >
        <p class="mb-3 text-sm font-medium text-n-slate-12">
          {{ t('AI_USAGE_REPORTS.PERIODS.TITLE') }}
        </p>
        <div class="overflow-x-auto">
          <table class="w-full text-sm text-left">
            <thead class="text-xs text-n-slate-11">
              <tr>
                <th class="pb-2 font-medium">
                  {{ t('AI_USAGE_REPORTS.PERIODS.START') }}
                </th>
                <th class="pb-2 font-medium">
                  {{ t('AI_USAGE_REPORTS.PERIODS.END') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('AI_USAGE_REPORTS.PERIODS.USED') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('AI_USAGE_REPORTS.PERIODS.LIMIT') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('AI_USAGE_REPORTS.PERIODS.REMAINING') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('AI_USAGE_REPORTS.PERIODS.RAG_USED') }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="period in report.periods"
                :key="period.period_start"
                class="border-t border-n-weak"
              >
                <td class="py-2">{{ formatDate(period.period_start) }}</td>
                <td class="py-2">
                  {{ formatDate(period.period_end_date || period.period_end) }}
                </td>
                <td class="py-2 text-right">{{ formatNumber(period.used) }}</td>
                <td class="py-2 text-right">
                  {{
                    period.limit
                      ? formatNumber(period.limit)
                      : t('AI_USAGE_REPORTS.CARDS.UNLIMITED')
                  }}
                </td>
                <td class="py-2 text-right">
                  {{
                    period.remaining === null
                      ? '—'
                      : formatNumber(period.remaining)
                  }}
                </td>
                <td class="py-2 text-right">
                  {{ formatNumber(period.rag_reindex_used) }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div
        v-if="isCreditMode && report.transactions.length > 0"
        class="p-4 border rounded-xl border-n-weak bg-n-solid-1"
      >
        <p class="mb-3 text-sm font-medium text-n-slate-12">
          {{ t('AI_USAGE_REPORTS.LEDGER.TITLE') }}
        </p>
        <div class="overflow-x-auto">
          <table class="w-full text-sm text-left">
            <thead class="text-xs text-n-slate-11">
              <tr>
                <th class="pb-2 font-medium">
                  {{ t('AI_USAGE_REPORTS.LEDGER.DATE') }}
                </th>
                <th class="pb-2 font-medium">
                  {{ t('AI_USAGE_REPORTS.LEDGER.REASON') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('AI_USAGE_REPORTS.LEDGER.DELTA') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('AI_USAGE_REPORTS.LEDGER.BALANCE') }}
                </th>
                <th class="pb-2 font-medium">
                  {{ t('AI_USAGE_REPORTS.LEDGER.NOTE') }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="transaction in report.transactions"
                :key="transaction.id"
                class="border-t border-n-weak"
              >
                <td class="py-2">{{ formatDate(transaction.created_at) }}</td>
                <td class="py-2 capitalize">{{ transaction.reason }}</td>
                <td
                  class="py-2 text-right"
                  :class="
                    transaction.delta > 0 ? 'text-n-teal-10' : 'text-n-slate-12'
                  "
                >
                  {{ formatDelta(transaction.delta) }}
                </td>
                <td class="py-2 text-right">
                  {{ formatNumber(transaction.balance_after) }}
                </td>
                <td class="py-2 text-n-slate-11">
                  {{ transaction.note || '—' }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div
        v-if="
          (isCreditMode
            ? report.transactions.length === 0
            : report.periods.length === 0) && series.length === 0
        "
        class="py-10 text-center text-n-slate-11"
      >
        {{ t('AI_USAGE_REPORTS.EMPTY') }}
      </div>
    </template>
  </div>
</template>
