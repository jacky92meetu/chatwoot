<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useCountdown } from 'dashboard/composables/useCountdown';
import { aiToolsRagRunsAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  hasSources: { type: Boolean, default: false },
  hasFileSources: { type: Boolean, default: false },
});
const emit = defineEmits(['finished']);

const { t } = useI18n();
const POLL_MS = 2000;
const IDLE_POLL_MS = 15000;

const runs = ref([]);
const stats = ref({ chunks: 0, pages: 0, sites: [] });
const reindexQuota = ref({});
const dailyLimit = ref({});
const waitSeconds = ref(0);
const isRunning = ref(false);
const isBusy = ref(false);
const busyByOther = ref(false);
const isStarting = ref(false);
const showAllRuns = ref(false);
let timer = null;

const dailySeconds = computed(
  () => dailyLimit.value.seconds_until_available || 0
);
const dailyCountdown = useCountdown(dailySeconds, () => load());
const waitCountdown = useCountdown(waitSeconds, () => load());

const latest = computed(() => runs.value[0]);
const visibleRuns = computed(() =>
  showAllRuns.value ? runs.value : runs.value.slice(0, 5)
);

const progressPercent = computed(() => {
  const total = latest.value?.pages_total || 0;
  if (!total) return 0;
  return Math.min(
    100,
    Math.round(((latest.value?.pages_done || 0) / total) * 100)
  );
});

const stageLabel = stage =>
  ({
    crawling: 'AI_TOOLS_SETTINGS.RAG.PANEL.STAGE_CRAWLING',
    embedding: 'AI_TOOLS_SETTINGS.RAG.PANEL.STAGE_EMBEDDING',
    swapping: 'AI_TOOLS_SETTINGS.RAG.PANEL.STAGE_SWAPPING',
    done: 'AI_TOOLS_SETTINGS.RAG.PANEL.STAGE_DONE',
    failed: 'AI_TOOLS_SETTINGS.RAG.PANEL.STAGE_FAILED',
  })[stage] || 'AI_TOOLS_SETTINGS.RAG.PANEL.STAGE_CRAWLING';

const errorMessage = error =>
  error?.response?.data?.error ||
  error?.response?.data?.message ||
  t('AI_TOOLS_SETTINGS.API.ERROR');

const reindexLabel = computed(() => {
  const quota = reindexQuota.value || {};
  if (quota.paused) {
    return t('AI_TOOLS_SETTINGS.RAG.PANEL.REINDEX_PAUSED', {
      pages: quota.pending_pages || 0,
      chunks: quota.pending_chunks || 0,
    });
  }
  if (quota.tokens_used === undefined || quota.tokens_used === null) {
    return '';
  }
  if (quota.free) return '';
  const key =
    quota.mode === 'credit'
      ? 'AI_TOOLS_SETTINGS.RAG.PANEL.REINDEX_TOKENS_CREDIT'
      : 'AI_TOOLS_SETTINGS.RAG.PANEL.REINDEX_TOKENS_CYCLE';
  return t(key, {
    tokens: quota.tokens_used || 0,
    credits: quota.credits_used || 0,
    per: quota.tokens_per_credit || quota.default_tokens_per_credit || '',
    pending: quota.pending_tokens || 0,
  });
});

const stopPolling = () => {
  clearTimeout(timer);
  timer = null;
};

const load = async () => {
  const wasRunning = isRunning.value;
  try {
    const { data } = await aiToolsRagRunsAPI.get();
    runs.value = data.runs;
    stats.value = data.stats;
    reindexQuota.value = data.reindex_quota || {};
    dailyLimit.value = data.daily_limit || {};
    waitSeconds.value = data.wait_seconds || 0;
    isRunning.value = data.running;
    isBusy.value = data.busy;
    busyByOther.value = data.busy_by_other;
  } catch (error) {
    useAlert(errorMessage(error));
  }
  if (isRunning.value || isBusy.value) {
    timer = setTimeout(load, POLL_MS);
  } else {
    if (wasRunning) emit('finished');
    timer = setTimeout(load, IDLE_POLL_MS);
  }
};

const start = async (fresh = false) => {
  if (fresh && !window.confirm(t('AI_TOOLS_SETTINGS.RAG.PANEL.FRESH_CONFIRM'))) {
    return;
  }
  isStarting.value = true;
  let started = false;
  try {
    await aiToolsRagRunsAPI.create(fresh ? { fresh: true } : {});
    started = true;
    useAlert(t('AI_TOOLS_SETTINGS.RAG.PANEL.STARTED'));
  } catch (error) {
    useAlert(errorMessage(error));
  } finally {
    isStarting.value = false;
  }
  stopPolling();
  if (started) isRunning.value = true;
  await load();
};

const statusLabel = status =>
  ({
    success: 'AI_TOOLS_SETTINGS.RAG.PANEL.SUCCESS',
    failed: 'AI_TOOLS_SETTINGS.RAG.PANEL.FAILED',
    running: 'AI_TOOLS_SETTINGS.RAG.PANEL.RUNNING_STATUS',
    paused: 'AI_TOOLS_SETTINGS.RAG.PANEL.PAUSED_STATUS',
  })[status];

const statusClass = status =>
  ({
    success: 'bg-n-teal-3 text-n-teal-11',
    failed: 'bg-n-ruby-3 text-n-ruby-11',
    running: 'bg-n-amber-3 text-n-amber-11',
    paused: 'bg-n-amber-3 text-n-amber-11',
  })[status];

const formatTime = value => (value ? new Date(value).toLocaleString() : '—');

onMounted(load);
onBeforeUnmount(stopPolling);
</script>

<template>
  <div class="flex flex-col gap-4 p-4 mb-4 border rounded-xl border-n-weak">
    <p
      v-if="dailyLimit.reached"
      class="p-3 mb-0 text-xs rounded-lg bg-n-amber-2 outline outline-1 outline-n-amber-6 text-n-amber-11"
      role="alert"
    >
      {{
        t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.DAILY_LIMIT_REACHED', {
          used: dailyLimit.used,
          limit: dailyLimit.limit,
        })
      }}
      <template v-if="dailyCountdown.active.value">
        {{
          t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.NEXT_REINDEX_IN', {
            time: dailyCountdown.text.value,
          })
        }}
      </template>
    </p>
    <p
      v-else-if="dailyLimit.limit > 0"
      class="p-3 mb-0 text-xs rounded-lg outline outline-1 outline-n-weak text-n-slate-12"
    >
      {{
        t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.DAILY_USAGE', {
          used: dailyLimit.used || 0,
          limit: dailyLimit.limit,
        })
      }}
    </p>
    <div class="grid grid-cols-1 gap-4 sm:grid-cols-2 sm:items-start">
      <div class="flex flex-col min-w-0 gap-3">
        <div class="flex gap-8">
          <div>
            <p class="mb-0 text-xs text-n-slate-11">
              {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.PAGES') }}
            </p>
            <p class="mb-0 text-xl font-medium text-n-slate-12">
              {{ stats.pages }}
            </p>
          </div>
          <div>
            <p class="mb-0 text-xs text-n-slate-11">
              {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.CHUNKS') }}
            </p>
            <p class="mb-0 text-xl font-medium text-n-slate-12">
              {{ stats.chunks }}
            </p>
          </div>
        </div>
        <p v-if="reindexLabel" class="mb-0 text-xs text-n-slate-11 break-words">
          {{ reindexLabel }}
        </p>
      </div>
      <div class="flex flex-col items-start gap-1 sm:items-end">
        <Button
          icon="i-lucide-refresh-cw"
          :label="
            t(
              isRunning
                ? 'AI_TOOLS_SETTINGS.RAG.PANEL.RUNNING'
                : isBusy
                  ? 'AI_TOOLS_SETTINGS.RAG.PANEL.BUSY'
                  : 'AI_TOOLS_SETTINGS.RAG.PANEL.START'
            )
          "
          :is-loading="isRunning || isStarting"
          :disabled="
            isRunning ||
            isBusy ||
            isStarting ||
            !props.hasSources ||
            dailyLimit.reached ||
            waitCountdown.active.value
          "
          @click="start(false)"
        />
        <Button
          icon="i-lucide-eraser"
          variant="faded"
          color="ruby"
          :label="t('AI_TOOLS_SETTINGS.RAG.PANEL.FRESH')"
          :title="t('AI_TOOLS_SETTINGS.RAG.PANEL.FRESH_HINT')"
          :disabled="
            isRunning ||
            isBusy ||
            isStarting ||
            !props.hasSources ||
            dailyLimit.reached ||
            waitCountdown.active.value
          "
          @click="start(true)"
        />
        <p
          v-if="waitCountdown.active.value && !dailyLimit.reached"
          class="mb-0 text-xs text-n-slate-11"
        >
          {{
            t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.WAIT_REINDEX', {
              time: waitCountdown.text.value,
            })
          }}
        </p>
        <p v-if="busyByOther" class="mb-0 text-xs text-n-amber-11">
          {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.BUSY_OTHER') }}
        </p>
        <p v-if="!props.hasSources" class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.NEEDS_SOURCE') }}
        </p>
        <p
          v-if="props.hasFileSources"
          class="mb-0 text-xs text-right text-n-slate-11"
        >
          {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.FILES_MANUAL') }}
        </p>
      </div>
    </div>

    <div v-if="isRunning && latest" class="flex flex-col gap-1">
      <div
        class="flex flex-wrap items-center justify-between gap-2 text-xs text-n-slate-11"
      >
        <span>{{ t(stageLabel(latest.stage)) }}</span>
        <span>
          {{
            t('AI_TOOLS_SETTINGS.RAG.PANEL.PROGRESS', {
              done: latest.pages_done || 0,
              total: latest.pages_total || 0,
            })
          }}
        </span>
      </div>
      <div class="w-full h-2 rounded bg-n-alpha-2">
        <div
          class="h-2 transition-all rounded bg-n-brand"
          :style="{ width: `${progressPercent}%` }"
        />
      </div>
      <div class="flex flex-wrap gap-3 text-xs text-n-slate-11">
        <span>
          {{
            t('AI_TOOLS_SETTINGS.RAG.PANEL.EMBEDDED', {
              count: latest.chunks_embedded || 0,
            })
          }}
        </span>
        <span>
          {{
            t('AI_TOOLS_SETTINGS.RAG.PANEL.REUSED', {
              count: latest.chunks_reused || 0,
            })
          }}
        </span>
        <span v-if="latest.current_page" class="break-all">
          {{
            t('AI_TOOLS_SETTINGS.RAG.PANEL.CURRENT_PAGE', {
              page: latest.current_page,
            })
          }}
        </span>
      </div>
    </div>

    <div
      v-if="latest && latest.status === 'failed'"
      class="p-3 text-sm rounded-lg bg-n-ruby-3 text-n-ruby-11 break-words"
    >
      {{ latest.error }}
    </div>

    <div>
      <p class="mb-2 text-sm font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.HISTORY') }}
      </p>
      <p v-if="!runs.length" class="mb-0 text-sm text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.NO_RUNS') }}
      </p>
      <ul v-else class="flex flex-col gap-2 pl-0 mb-0 list-none">
        <li
          v-for="run in visibleRuns"
          :key="run.id"
          class="flex flex-col gap-1 p-2 text-sm rounded-lg bg-n-alpha-1"
        >
          <div class="flex flex-wrap items-center gap-3">
            <span
              class="px-2 py-0.5 text-xs font-medium rounded-md"
              :class="statusClass(run.status)"
            >
              {{ t(statusLabel(run.status)) }}
            </span>
            <span class="text-n-slate-11">{{
              formatTime(run.started_at)
            }}</span>
            <span
              v-if="run.fresh"
              class="px-1.5 py-0.5 text-xs rounded bg-n-ruby-3 text-n-ruby-11"
            >
              {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.FRESH_BADGE') }}
            </span>
            <span v-if="run.status === 'success'" class="text-n-slate-12">
              {{
                t('AI_TOOLS_SETTINGS.RAG.PANEL.RESULT', {
                  pages: run.pages,
                  chunks: run.chunks,
                  seconds: run.duration_seconds ?? 0,
                })
              }}
            </span>
            <span v-if="run.added_count" class="text-n-teal-11">
              {{
                t('AI_TOOLS_SETTINGS.RAG.PANEL.ADDED', { count: run.added_count })
              }}
            </span>
            <span v-if="run.removed_count" class="text-n-ruby-11">
              {{
                t('AI_TOOLS_SETTINGS.RAG.PANEL.REMOVED', {
                  count: run.removed_count,
                })
              }}
            </span>
          </div>
          <p
            v-if="run.status === 'failed' && run.error"
            class="mb-0 text-xs break-words text-n-slate-11"
          >
            {{ run.error }}
          </p>
        </li>
      </ul>
      <div v-if="runs.length > 5" class="flex justify-center mt-2">
        <button
          type="button"
          class="text-xs font-medium text-n-brand hover:underline"
          @click="showAllRuns = !showAllRuns"
        >
          {{
            t(
              showAllRuns
                ? 'AI_TOOLS_SETTINGS.RAG.PANEL.SHOW_LESS'
                : 'AI_TOOLS_SETTINGS.RAG.PANEL.SHOW_MORE'
            )
          }}
        </button>
      </div>
    </div>
  </div>
</template>
