/* eslint-disable @intlify/vue-i18n/no-dynamic-keys */
<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import Button from 'dashboard/components-next/button/Button.vue';
import {
  BaseTable,
  BaseTableCell,
  BaseTableRow,
} from 'dashboard/components-next/table';
import { n8nAiUnansweredQueriesAPI } from 'dashboard/api/n8nSettings';
import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';

const { t, te } = useI18n();

const records = ref([]);
const meta = ref({});
const isLoading = ref(false);
const updatingId = ref(null);
const searchQuery = ref('');
const statusFilter = ref('open');
const originFilter = ref('all');
const page = ref(1);
const recordToDelete = ref(null);
const showDeleteConfirmation = ref(false);
const gapSettings = ref({});
const feature = ref({ gap_fix_enabled: true, gap_auto_fix_enabled: true });
const isSavingSettings = ref(false);
const reviewRecord = ref(null);
const isManualReview = ref(false);
const reviewQuestion = ref('');
const reviewAnswer = ref('');
const reviewUrl = ref('');
const isReviewBusy = ref(false);
const isAnalyzingAll = ref(false);
let pollTimer = null;

const hasMore = computed(() => (meta.value.count || 0) > records.value.length);

const filteredRecords = computed(() => {
  const query = searchQuery.value.trim().toLowerCase();
  if (!query) return records.value;
  return records.value.filter(record =>
    [record.question, record.reason, record.source]
      .filter(Boolean)
      .some(value => value.toLowerCase().includes(query))
  );
});

const headers = computed(() => [
  t('N8N_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.DATE'),
  t('N8N_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.QUESTION'),
  t('N8N_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.REASON'),
  t('N8N_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.SOURCES'),
  t('N8N_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.REPEATS'),
  t('N8N_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.STATUS'),
  t('N8N_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.ACTIONS'),
]);

const statusOptions = computed(() => [
  { value: 'all', label: t('N8N_SETTINGS.KNOWLEDGE_GAPS.ALL_STATUSES') },
  ...['open', 'resolved', 'ignored'].map(status => ({
    value: status,
    label: t(`N8N_SETTINGS.KNOWLEDGE_GAPS.STATUSES.${status}`),
  })),
  {
    value: 'suggested',
    label: t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.SUGGESTED_FILTER', {
      count: meta.value.suggested_count || 0,
    }),
  },
]);

const approveCharge = computed(
  () => Number(gapSettings.value.approveChargeCredits) || 0
);

const fixStatusLabel = status => {
  const key = `N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.STATUSES.${status}`;
  return te(key) ? t(key) : status;
};

const fixStatusClass = status =>
  ({
    queued: 'bg-n-slate-3 text-n-slate-11',
    analyzing: 'bg-n-slate-3 text-n-slate-11',
    ready: 'bg-n-blue-3 text-n-blue-11',
    approved: 'bg-n-teal-3 text-n-teal-11',
    failed: 'bg-n-ruby-3 text-n-ruby-11',
    rejected: 'bg-n-slate-3 text-n-slate-11',
  })[status] || 'bg-n-slate-3 text-n-slate-11';

const isFixBusy = record => ['queued', 'analyzing'].includes(record.fix_status);

const showAnalyse = record =>
  record.status === 'open' &&
  record.analyzable &&
  !['queued', 'analyzing', 'ready', 'approved', 'rejected'].includes(
    record.fix_status
  );

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR');

const formatDate = value => (value ? new Date(value).toLocaleString() : '—');

const reasonLabel = reason => {
  const key = `N8N_SETTINGS.KNOWLEDGE_GAPS.REASONS.${reason}`;
  return te(key) ? t(key) : reason || '—';
};

const outcomeLabel = outcome => {
  if (!outcome) return null;
  const key = `N8N_SETTINGS.KNOWLEDGE_GAPS.OUTCOMES.${outcome}`;
  return te(key) ? t(key) : outcome;
};

const statusLabel = status => {
  const key = `N8N_SETTINGS.KNOWLEDGE_GAPS.STATUSES.${status}`;
  return te(key) ? t(key) : status;
};

const statusClass = status =>
  ({
    open: 'bg-n-amber-3 text-n-amber-11',
    resolved: 'bg-n-teal-3 text-n-teal-11',
    ignored: 'bg-n-slate-3 text-n-slate-11',
  })[status] || 'bg-n-slate-3 text-n-slate-11';

const intentRouteLabel = record =>
  [record.intent, record.route].filter(Boolean).join(' · ');

const fetchRecords = async ({ append = false } = {}) => {
  isLoading.value = true;
  try {
    const nextPage = append ? page.value + 1 : 1;
    const suggested = statusFilter.value === 'suggested';
    const { data } = await n8nAiUnansweredQueriesAPI.get({
      status: ['all', 'suggested'].includes(statusFilter.value)
        ? undefined
        : statusFilter.value,
      fix_status: suggested ? 'ready' : undefined,
      origin: originFilter.value === 'all' ? undefined : originFilter.value,
      page: nextPage,
    });
    const payload = data.payload || [];
    records.value = append ? [...records.value, ...payload] : payload;
    page.value = nextPage;
    meta.value = data.meta || {};
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('N8N_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR')
    );
  } finally {
    isLoading.value = false;
  }
};

const loadMore = () => fetchRecords({ append: true });

const updateStatus = async (record, status) => {
  updatingId.value = record.id;
  try {
    await n8nAiUnansweredQueriesAPI.update(record.id, {
      n8n_ai_unanswered_query: { status },
    });
    await fetchRecords();
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('N8N_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR')
    );
  } finally {
    updatingId.value = null;
  }
};

const requestDelete = record => {
  recordToDelete.value = record;
  showDeleteConfirmation.value = true;
};

const closeDeleteConfirmation = () => {
  showDeleteConfirmation.value = false;
  recordToDelete.value = null;
};

const deleteRecord = async () => {
  if (!recordToDelete.value) return;
  updatingId.value = recordToDelete.value.id;
  try {
    await n8nAiUnansweredQueriesAPI.delete(recordToDelete.value.id);
    closeDeleteConfirmation();
    await fetchRecords();
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('N8N_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR')
    );
  } finally {
    updatingId.value = null;
  }
};

const schedulePoll = () => {
  clearTimeout(pollTimer);
  if (!records.value.some(isFixBusy)) return;
  pollTimer = setTimeout(async () => {
    await fetchRecords();
    schedulePoll();
  }, 5000);
};

const refresh = async () => {
  await fetchRecords();
  schedulePoll();
};

const loadSettings = async () => {
  try {
    const { data } = await n8nAiUnansweredQueriesAPI.getSettings();
    gapSettings.value = data.settings || {};
    feature.value = data.feature || feature.value;
  } catch (error) {
    useAlert(apiError(error));
  }
};

const saveSettings = async changes => {
  isSavingSettings.value = true;
  try {
    const { data } = await n8nAiUnansweredQueriesAPI.updateSettings(changes);
    gapSettings.value = data.settings || {};
    useAlert(t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.SETTINGS_SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSavingSettings.value = false;
  }
};

const toggleAutoFix = event => saveSettings({ autoFix: event.target.checked });

const analyse = async record => {
  updatingId.value = record.id;
  try {
    await n8nAiUnansweredQueriesAPI.analyze(record.id);
    await refresh();
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    updatingId.value = null;
  }
};

const analyseAll = async () => {
  isAnalyzingAll.value = true;
  try {
    const { data } = await n8nAiUnansweredQueriesAPI.analyzeAll();
    useAlert(
      t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.QUEUED_COUNT', { count: data.queued })
    );
    await refresh();
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isAnalyzingAll.value = false;
  }
};

const openReview = record => {
  isManualReview.value = false;
  reviewRecord.value = record;
  reviewQuestion.value = record.ai_analysis?.faq_question || record.question;
  reviewAnswer.value = record.ai_analysis?.faq_answer || '';
  reviewUrl.value = '';
};

const openManualFix = record => {
  isManualReview.value = true;
  reviewRecord.value = record;
  reviewQuestion.value = record.question;
  reviewAnswer.value = '';
  reviewUrl.value = '';
};

const showManualFix = record =>
  record.status === 'open' &&
  !['queued', 'analyzing', 'approved'].includes(record.fix_status);

const closeReview = () => {
  reviewRecord.value = null;
};

const approveFix = async () => {
  isReviewBusy.value = true;
  try {
    const save = isManualReview.value
      ? n8nAiUnansweredQueriesAPI.manualFix
      : n8nAiUnansweredQueriesAPI.approve;
    await save.call(n8nAiUnansweredQueriesAPI, reviewRecord.value.id, {
      question: reviewQuestion.value,
      answer: reviewAnswer.value,
      url: reviewUrl.value.trim(),
    });
    useAlert(t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVED_ALERT'));
    closeReview();
    await refresh();
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isReviewBusy.value = false;
  }
};

const rejectFix = async () => {
  isReviewBusy.value = true;
  try {
    await n8nAiUnansweredQueriesAPI.reject(reviewRecord.value.id);
    closeReview();
    await refresh();
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isReviewBusy.value = false;
  }
};

const verdictLabel = verdict => {
  const key = `N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.VERDICTS.${verdict}`;
  return te(key) ? t(key) : verdict || '—';
};

onMounted(async () => {
  await Promise.all([refresh(), loadSettings()]);
});
onBeforeUnmount(() => clearTimeout(pollTimer));
</script>

<template>
  <SettingsLayout
    :is-loading="isLoading"
    :loading-message="t('N8N_SETTINGS.LOADING')"
    :no-records-found="!isLoading && !records.length"
    :no-records-message="t('N8N_SETTINGS.NO_RECORDS')"
  >
    <template #header>
      <BaseSettingsHeader
        v-model:search-query="searchQuery"
        :title="t('N8N_SETTINGS.KNOWLEDGE_GAPS.TITLE')"
        :description="t('N8N_SETTINGS.KNOWLEDGE_GAPS.DESCRIPTION')"
        :search-placeholder="
          t('N8N_SETTINGS.KNOWLEDGE_GAPS.SEARCH_PLACEHOLDER')
        "
      >
        <template #count>
          <span class="text-body-main text-n-slate-11">
            {{
              t('N8N_SETTINGS.KNOWLEDGE_GAPS.OPEN_COUNT', {
                count: meta.open_count || 0,
              })
            }}
          </span>
        </template>
        <template #actions>
          <label
            v-if="feature.gap_fix_enabled && feature.gap_auto_fix_enabled"
            class="flex items-center gap-2 text-xs text-n-slate-11 cursor-pointer"
          >
            <input
              type="checkbox"
              class="!mb-0"
              :checked="!!gapSettings.autoFix"
              :disabled="isSavingSettings"
              @change="toggleAutoFix"
            />
            {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.AUTO_FIX') }}
          </label>
          <Button
            v-if="feature.gap_fix_enabled"
            faded
            slate
            sm
            icon="i-lucide-sparkles"
            :label="t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.ANALYSE_ALL')"
            :is-loading="isAnalyzingAll"
            @click="analyseAll"
          />
          <label class="flex items-center gap-2 text-xs text-n-slate-11">
            {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.STATUS_FILTER') }}
            <select
              v-model="statusFilter"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              @change="refresh()"
            >
              <option
                v-for="option in statusOptions"
                :key="option.value"
                :value="option.value"
              >
                {{ option.label }}
              </option>
            </select>
          </label>
          <label class="flex items-center gap-2 text-xs text-n-slate-11">
            {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.ORIGIN_FILTER') }}
            <select
              v-model="originFilter"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              @change="refresh()"
            >
              <option value="all">
                {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.ALL') }}
              </option>
              <option value="conversation">
                {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.CONVERSATION') }}
              </option>
              <option value="playground">
                {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.PLAYGROUND') }}
              </option>
            </select>
          </label>
        </template>
      </BaseSettingsHeader>
    </template>

    <template #body>
      <p
        v-if="!feature.gap_fix_enabled"
        class="p-3 mb-4 text-xs rounded-lg outline outline-1 outline-n-weak text-n-slate-11"
      >
        {{ t('N8N_SETTINGS.GAP_FEATURE.DISABLED_NOTICE') }}
      </p>
      <BaseTable
        :headers="headers"
        :items="filteredRecords"
        :no-data-message="t('N8N_SETTINGS.NO_RESULTS')"
      >
        <template #row="{ items }">
          <BaseTableRow v-for="record in items" :key="record.id" :item="record">
            <BaseTableCell class="align-top whitespace-nowrap">
              <span class="text-xs text-n-slate-11">{{
                formatDate(record.created_at)
              }}</span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <p class="mb-1 text-sm text-n-slate-12 [overflow-wrap:anywhere]">
                {{ record.question }}
              </p>
              <span
                v-if="record.origin === 'playground'"
                class="inline-block px-2 py-0.5 mb-1 text-xs rounded-full bg-n-iris-3 text-n-iris-11"
              >
                {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.PLAYGROUND') }}
              </span>
              <p
                v-if="record.intent || record.route"
                class="mb-0 text-xs text-n-slate-11"
              >
                {{ intentRouteLabel(record) }}
              </p>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <span class="block text-sm text-n-slate-12">{{
                reasonLabel(record.reason)
              }}</span>
              <span
                v-if="record.outcome"
                class="block mt-1 text-xs text-n-slate-11"
              >
                {{ outcomeLabel(record.outcome) }}
              </span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <div
                v-if="record.rag_sources?.length"
                class="flex flex-col gap-1"
              >
                <span
                  v-for="source in record.rag_sources"
                  :key="source"
                  class="text-xs text-n-slate-11 [overflow-wrap:anywhere]"
                >
                  {{ source }}
                </span>
              </div>
              <span v-else class="text-xs text-n-slate-11">
                {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.NO_SOURCES') }}
              </span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <span class="text-sm text-n-slate-12">{{
                record.occurrences || 1
              }}</span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <span
                class="inline-flex px-2 py-0.5 text-xs font-medium rounded-md"
                :class="statusClass(record.status)"
              >
                {{ statusLabel(record.status) }}
              </span>
              <span
                v-if="record.fix_status"
                class="inline-flex px-2 py-0.5 mt-1 text-xs font-medium rounded-md"
                :class="fixStatusClass(record.fix_status)"
              >
                {{ fixStatusLabel(record.fix_status) }}
              </span>
              <p
                v-if="record.fix_status === 'failed' && record.ai_analysis?.error"
                class="mt-1 mb-0 text-xs text-n-ruby-11 [overflow-wrap:anywhere]"
              >
                {{ record.ai_analysis.error }}
              </p>
            </BaseTableCell>

            <BaseTableCell align="end" class="align-top">
              <div class="flex justify-end gap-2">
                <Button
                  v-if="showAnalyse(record) && feature.gap_fix_enabled"
                  v-tooltip.top="
                    approveCharge > 0
                      ? t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.ANALYSE_CHARGED', {
                          count: approveCharge,
                        })
                      : t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.ANALYSE')
                  "
                  icon="i-lucide-sparkles"
                  slate
                  sm
                  :is-loading="updatingId === record.id"
                  @click="analyse(record)"
                />
                <Button
                  v-if="showManualFix(record) && feature.gap_fix_enabled"
                  v-tooltip.top="t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.MANUAL_FIX')"
                  icon="i-lucide-pencil-line"
                  slate
                  sm
                  @click="openManualFix(record)"
                />
                <Button
                  v-if="record.fix_status === 'ready' && feature.gap_fix_enabled"
                  v-tooltip.top="t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.REVIEW')"
                  icon="i-lucide-clipboard-check"
                  blue
                  sm
                  @click="openReview(record)"
                />
                <Button
                  v-if="record.status === 'open'"
                  v-tooltip.top="
                    t('N8N_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.RESOLVE')
                  "
                  icon="i-lucide-check"
                  slate
                  sm
                  :is-loading="updatingId === record.id"
                  @click="updateStatus(record, 'resolved')"
                />
                <Button
                  v-if="record.status === 'open'"
                  v-tooltip.top="
                    t('N8N_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.IGNORE')
                  "
                  icon="i-lucide-eye-off"
                  slate
                  sm
                  :is-loading="updatingId === record.id"
                  @click="updateStatus(record, 'ignored')"
                />
                <Button
                  v-if="record.status !== 'open'"
                  v-tooltip.top="
                    t('N8N_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.REOPEN')
                  "
                  icon="i-lucide-rotate-ccw"
                  slate
                  sm
                  :is-loading="updatingId === record.id"
                  @click="updateStatus(record, 'open')"
                />
                <Button
                  v-tooltip.top="
                    t('N8N_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.DELETE')
                  "
                  icon="i-woot-bin"
                  ruby
                  faded
                  sm
                  @click="requestDelete(record)"
                />
              </div>
            </BaseTableCell>
          </BaseTableRow>
        </template>
      </BaseTable>
      <div v-if="hasMore" class="flex justify-center p-4">
        <Button
          faded
          slate
          size="sm"
          :label="t('N8N_SETTINGS.KNOWLEDGE_GAPS.LOAD_MORE')"
          @click="loadMore"
        />
      </div>
    </template>
  </SettingsLayout>

  <woot-modal :show="!!reviewRecord" :on-close="closeReview">
    <div v-if="reviewRecord" class="flex flex-col gap-3 p-6">
      <h3 class="mb-0 text-lg font-medium text-n-slate-12">
        {{
          isManualReview
            ? t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.MANUAL_TITLE')
            : t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.REVIEW_TITLE')
        }}
      </h3>
      <p class="mb-0 text-sm text-n-slate-11">
        <span class="font-medium">{{ reviewRecord.question }}</span>
      </p>
      <div
        v-if="!isManualReview"
        class="p-3 text-xs rounded-lg bg-n-alpha-black2 text-n-slate-11"
      >
        <p class="mb-1">
          <span class="font-medium">{{
            t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.VERDICT')
          }}</span>
          {{ verdictLabel(reviewRecord.ai_analysis?.verdict) }}
          <template v-if="reviewRecord.ai_analysis?.confidence">
            · {{ reviewRecord.ai_analysis.confidence }}
          </template>
        </p>
        <p v-if="reviewRecord.ai_analysis?.summary" class="mb-1">
          {{ reviewRecord.ai_analysis.summary }}
        </p>
        <p v-if="reviewRecord.ai_analysis?.root_cause" class="mb-1">
          {{ reviewRecord.ai_analysis.root_cause }}
        </p>
        <p v-if="reviewRecord.ai_analysis?.admin_notes" class="mb-1">
          {{ reviewRecord.ai_analysis.admin_notes }}
        </p>
      </div>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.FAQ_QUESTION') }}
        <input v-model="reviewQuestion" type="text" />
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.FAQ_ANSWER') }}
        <textarea v-model="reviewAnswer" rows="6" />
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.URL_LABEL') }}
        <input
          v-model="reviewUrl"
          type="url"
          :placeholder="t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.URL_PLACEHOLDER')"
        />
      </label>
      <p v-if="reviewUrl.trim()" class="mb-0 text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.URL_NOTICE') }}
      </p>
      <p
        v-if="!isManualReview && !reviewAnswer.trim() && !reviewUrl.trim()"
        class="mb-0 text-xs text-n-amber-11"
      >
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.NO_DRAFT') }}
      </p>
      <p class="mb-0 text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.FREE_NOTICE') }}
      </p>
      <div class="flex justify-end gap-2">
        <Button
          v-if="!isManualReview && !reviewRecord.fix_auto"
          faded
          slate
          :label="t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.REJECT')"
          :disabled="isReviewBusy"
          @click="rejectFix"
        />
        <Button
          :label="
            isManualReview
              ? t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.MANUAL_SAVE')
              : t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVE')
          "
          :is-loading="isReviewBusy"
          :disabled="!reviewAnswer.trim() && !reviewUrl.trim()"
          @click="approveFix"
        />
      </div>
    </div>
  </woot-modal>

  <woot-delete-modal
    v-model:show="showDeleteConfirmation"
    :on-close="closeDeleteConfirmation"
    :on-confirm="deleteRecord"
    :title="t('N8N_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.TITLE')"
    :message="t('N8N_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.MESSAGE')"
    :message-value="recordToDelete?.question || ''"
    :confirm-text="t('N8N_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.YES')"
    :reject-text="t('N8N_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.NO')"
  />
</template>
