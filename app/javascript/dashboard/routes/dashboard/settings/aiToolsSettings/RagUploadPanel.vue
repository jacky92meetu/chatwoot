<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { aiToolsRagUploadsAPI } from 'dashboard/api/aiToolsSettings';

const props = defineProps({
  // Active tab of the knowledge base page.
  view: { type: String, default: 'history' },
});
const emit = defineEmits(['completed']);

const { t } = useI18n();
const uploads = ref([]);
const isLoading = ref(false);
const seenCompleted = new Set();
let timer = null;

const formatUpdated = upload => {
  const value = upload.finished_at || upload.updated_at;
  return value ? new Date(value).toLocaleString() : '';
};

const activeUploads = computed(() =>
  uploads.value.filter(upload => upload.active)
);
const recentUploads = computed(() => uploads.value.slice(0, 8));
const visibleUploads = computed(() =>
  props.view === 'indexing' ? activeUploads.value : recentUploads.value
);
const isVisible = computed(
  () =>
    props.view === 'history' ||
    (props.view === 'indexing' && activeUploads.value.length > 0)
);

const stageLabel = stage =>
  ({
    queued: 'AI_TOOLS_SETTINGS.RAG_UPLOAD.STAGES.QUEUED',
    extracting: 'AI_TOOLS_SETTINGS.RAG_UPLOAD.STAGES.EXTRACTING',
    indexing: 'AI_TOOLS_SETTINGS.RAG_UPLOAD.STAGES.INDEXING',
    done: 'AI_TOOLS_SETTINGS.RAG_UPLOAD.STAGES.DONE',
    failed: 'AI_TOOLS_SETTINGS.RAG_UPLOAD.STAGES.FAILED',
  })[stage] || 'AI_TOOLS_SETTINGS.RAG_UPLOAD.STAGES.QUEUED';

const statusClass = status =>
  ({
    success: 'bg-n-teal-3 text-n-teal-11',
    failed: 'bg-n-ruby-3 text-n-ruby-11',
    queued: 'bg-n-slate-3 text-n-slate-11',
    extracting: 'bg-n-amber-3 text-n-amber-11',
    indexing: 'bg-n-amber-3 text-n-amber-11',
  })[status] || 'bg-n-slate-3 text-n-slate-11';

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsRagUploadsAPI.get();
    uploads.value = data.uploads || [];
    uploads.value
      .filter(upload => ['success', 'failed'].includes(upload.status))
      .forEach(upload => {
        if (!seenCompleted.has(upload.id)) {
          seenCompleted.add(upload.id);
          emit('completed', upload);
        }
      });
  } finally {
    isLoading.value = false;
    clearTimeout(timer);
    timer = setTimeout(load, activeUploads.value.length ? 2000 : 15000);
  }
};

const refresh = () => load();

onMounted(load);
onBeforeUnmount(() => clearTimeout(timer));
defineExpose({ refresh });
</script>

<template>
  <div v-show="isVisible" class="p-4 mb-4 border rounded-xl border-n-weak">
    <div class="flex items-center justify-between gap-3 mb-3">
      <h3 class="mb-0 text-sm font-medium text-n-slate-12">
        {{
          view === 'indexing'
            ? t('AI_TOOLS_SETTINGS.RAG_UPLOAD.ACTIVE_TITLE')
            : t('AI_TOOLS_SETTINGS.RAG_UPLOAD.TITLE')
        }}
      </h3>
      <span v-if="isLoading" class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RAG_UPLOAD.LOADING') }}
      </span>
    </div>
    <div v-if="!visibleUploads.length" class="text-sm text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.RAG_UPLOAD.NO_UPLOADS') }}
    </div>
    <div v-else class="flex flex-col gap-2">
      <div
        v-for="upload in visibleUploads"
        :key="upload.id"
        class="flex flex-col gap-1 p-2 text-sm rounded-lg bg-n-alpha-1"
      >
        <div class="flex flex-wrap items-center gap-2">
          <span class="font-medium text-n-slate-12">{{ upload.filename }}</span>
          <span
            class="px-2 py-0.5 text-xs rounded-md"
            :class="statusClass(upload.status)"
          >
            {{ t(stageLabel(upload.stage || upload.status)) }}
          </span>
          <span v-if="upload.source_name" class="text-xs text-n-slate-11">
            {{ upload.source_name }}
          </span>
        </div>
        <div v-if="upload.active" class="w-full h-2 rounded bg-n-alpha-2">
          <div
            class="h-2 transition-all rounded bg-n-brand"
            :style="{ width: `${upload.percent || 0}%` }"
          />
        </div>
        <div class="flex flex-wrap gap-3 text-xs text-n-slate-11">
          <span>{{
            t('AI_TOOLS_SETTINGS.RAG_UPLOAD.PROGRESS', {
              percent: upload.percent || 0,
            })
          }}</span>
          <span v-if="upload.pages">{{
            t('AI_TOOLS_SETTINGS.RAG_UPLOAD.PAGES', { count: upload.pages })
          }}</span>
          <span v-if="upload.chunks">{{
            t('AI_TOOLS_SETTINGS.RAG_UPLOAD.CHUNKS', { count: upload.chunks })
          }}</span>
          <span v-if="formatUpdated(upload)">{{
            t('AI_TOOLS_SETTINGS.RAG_UPLOAD.UPDATED', {
              date: formatUpdated(upload),
            })
          }}</span>
        </div>
        <p v-if="upload.error" class="mb-0 text-xs text-n-ruby-11 break-words">
          {{ upload.error }}
        </p>
      </div>
    </div>
  </div>
</template>
