<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsSpokeConfigsAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';

defineProps({
  pendingCount: { type: Number, default: 0 },
});
const emit = defineEmits(['changed']);
const { t } = useI18n();

const progress = ref({ state: 'idle' });
const isStarting = ref(false);
let timer = null;

const isRunning = computed(() => progress.value.state === 'running');
const isFinished = computed(() => progress.value.state === 'finished');
const percent = computed(() => {
  const { total, done } = progress.value;
  return total ? Math.round((done / total) * 100) : 0;
});

const stopPolling = () => {
  clearInterval(timer);
  timer = null;
};

const poll = async () => {
  try {
    const { data } = await aiToolsSpokeConfigsAPI.verifyPendingStatus();
    const wasRunning = isRunning.value;
    progress.value = data;
    if (wasRunning) emit('changed');
    if (data.state !== 'running') stopPolling();
  } catch (error) {
    stopPolling();
  }
};

const startPolling = () => {
  if (!timer) timer = setInterval(poll, 2000);
};

const start = async () => {
  // eslint-disable-next-line no-alert
  if (
    !window.confirm(t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.VERIFY_ALL_CONFIRM'))
  ) {
    return;
  }
  isStarting.value = true;
  try {
    const { data } = await aiToolsSpokeConfigsAPI.startVerifyPending();
    progress.value = data;
    startPolling();
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    isStarting.value = false;
  }
};

onMounted(async () => {
  await poll();
  if (isRunning.value) startPolling();
});
onBeforeUnmount(stopPolling);
</script>

<template>
  <div
    v-if="pendingCount > 0 || isRunning || isFinished"
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
  >
    <div class="flex flex-wrap items-center justify-between gap-3">
      <p class="mb-0 text-sm text-n-slate-12">
        <template v-if="isRunning">
          {{
            t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.VERIFY_PROGRESS', {
              done: progress.done,
              total: progress.total,
            })
          }}
        </template>
        <template v-else-if="isFinished">
          {{
            t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.VERIFY_SUMMARY', {
              passed: progress.passed,
              failed: progress.failed,
              skipped: progress.skipped,
            })
          }}
          <template v-if="progress.remaining > 0">
            {{
              t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.VERIFY_MORE', {
                count: progress.remaining,
              })
            }}
          </template>
        </template>
        <template v-else>
          {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.STATUS.PENDING_HINT') }}
        </template>
      </p>
      <Button
        sm
        :label="
          t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.VERIFY_ALL', {
            count: pendingCount,
          })
        "
        :is-loading="isStarting || isRunning"
        :disabled="pendingCount === 0 || isRunning"
        @click="start"
      />
    </div>
    <div v-if="isRunning" class="h-2 mt-3 rounded bg-n-slate-3">
      <div
        class="h-2 rounded bg-n-brand transition-all"
        :style="{ width: `${percent}%` }"
      />
    </div>
    <ul
      v-if="isFinished && progress.results?.length"
      class="pr-1 mt-3 mb-0 overflow-y-auto text-xs max-h-48"
    >
      <li
        v-for="item in progress.results.filter(r => r.outcome !== 'passed')"
        :key="item.name"
        class="text-n-slate-11"
      >
        <span class="font-medium text-n-slate-12">{{ item.name }}</span>
        – {{ item.message }}
      </li>
    </ul>
  </div>
</template>
