<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useCountdown } from 'dashboard/composables/useCountdown';
import { aiToolsRagRunsAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  // Active tab of the knowledge base page. Stays mounted so polling continues.
  view: { type: String, default: 'indexing' },
  hasSources: { type: Boolean, default: false },
  hasFileSources: { type: Boolean, default: false },
});
const emit = defineEmits(['finished']);

const { t } = useI18n();
const POLL_MS = 2000;
const IDLE_POLL_MS = 15000;

const runs = ref([]);
const stats = ref({ chunks: 0, pages: 0, sites: [] });
const dailyLimit = ref({});
const reindexQuota = ref({});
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

// Credit totals live in the usage card; only a paused re-index is shown here.
const pausedLabel = computed(() => {
  const quota = reindexQuota.value || {};
  if (!quota.paused) return '';
  return t('AI_TOOLS_SETTINGS.RAG.PANEL.REINDEX_PAUSED', {
    pages: quota.pending_pages || 0,
    chunks: quota.pending_chunks || 0,
  });
});

const isStartDisabled = computed(
  () =>
    isRunning.value ||
    isBusy.value ||
    isStarting.value ||
    !props.hasSources ||
    dailyLimit.value.reached ||
    waitCountdown.active.value
);

// Only the most important message is shown, so notices never stack up.
const notice = computed(() => {
  const warning = text => ({
    text,
    icon: 'i-lucide-triangle-alert',
    class: 'text-n-amber-11',
  });
  const info = text => ({
    text,
    icon: 'i-lucide-info',
    class: 'text-n-slate-11',
  });

  if (dailyLimit.value.reached) {
    const reached = t(
      'AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.DAILY_LIMIT_REACHED',
      { used: dailyLimit.value.used, limit: dailyLimit.value.limit }
    );
    const next = dailyCountdown.active.value
      ? t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.NEXT_REINDEX_IN', {
          time: dailyCountdown.text.value,
        })
      : '';
    return warning(`${reached} ${next}`.trim());
  }
  if (pausedLabel.value) return warning(pausedLabel.value);
  if (busyByOther.value) {
    return warning(t('AI_TOOLS_SETTINGS.RAG.PANEL.BUSY_OTHER'));
  }
  if (waitCountdown.active.value) {
    return info(
      t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.WAIT_REINDEX', {
        time: waitCountdown.text.value,
      })
    );
  }
  if (!props.hasSources) {
    return info(t('AI_TOOLS_SETTINGS.RAG.PANEL.NEEDS_SOURCE'));
  }
  if (props.hasFileSources) {
    return info(t('AI_TOOLS_SETTINGS.RAG.PANEL.FILES_MANUAL'));
  }
  return null;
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
    dailyLimit.value = data.daily_limit || {};
    reindexQuota.value = data.reindex_quota || {};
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
  <div
    v-show="view !== 'sources'"
    class="flex flex-col gap-4 p-4 mb-4 border rounded-xl border-n-weak"
  >
    <div v-show="view === 'indexing'" class="flex flex-col gap-3">
      <div class="flex flex-wrap items-center justify-between gap-4">
        <div class="flex gap-6">
          <p class="flex items-baseline gap-1.5 mb-0">
            <span class="text-xl font-medium text-n-slate-12">
              {{ stats.pages }}
            </span>
            <span class="text-xs text-n-slate-11">
              {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.PAGES') }}
            </span>
          </p>
          <p class="flex items-baseline gap-1.5 mb-0">
            <span class="text-xl font-medium text-n-slate-12">
              {{ stats.chunks }}
            </span>
            <span class="text-xs text-n-slate-11">
              {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.CHUNKS') }}
            </span>
          </p>
        </div>
        <div class="flex flex-wrap items-center gap-2">
          <Button
            icon="i-lucide-eraser"
            variant="ghost"
            color="slate"
            size="sm"
            :label="t('AI_TOOLS_SETTINGS.RAG.PANEL.FRESH')"
            :title="t('AI_TOOLS_SETTINGS.RAG.PANEL.FRESH_HINT')"
            :disabled="isStartDisabled"
            @click="start(true)"
          />
          <Button
            icon="i-lucide-refresh-cw"
            size="sm"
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
            :disabled="isStartDisabled"
            @click="start(false)"
          />
        </div>
      </div>
      <p
        v-if="notice"
        class="flex items-start gap-2 pt-3 mb-0 text-xs border-t border-n-weak"
        :class="notice.class"
      >
        <span class="flex-shrink-0 mt-0.5 size-3.5" :class="notice.icon" />
        {{ notice.text }}
      </p>
    </div>

    <div
      v-if="isRunning && latest"
      v-show="view === 'indexing'"
      class="flex flex-col gap-1"
    >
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
          class="h-2 transition-all duration-700 ease-out rounded bg-n-brand"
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
      v-show="view === 'indexing'"
      class="flex items-start gap-2 p-3 text-xs rounded-lg bg-n-ruby-3 text-n-ruby-11"
    >
      <span class="flex-shrink-0 mt-0.5 size-3.5 i-lucide-circle-x" />
      <div class="min-w-0 break-words">
        <p class="mb-0 font-medium">
          {{ t('AI_TOOLS_SETTINGS.RAG.PANEL.LAST_RUN_FAILED') }}
          · {{ formatTime(latest.started_at) }}
        </p>
        <p class="mb-0">{{ latest.error }}</p>
      </div>
    </div>

    <div v-show="view === 'history'">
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
