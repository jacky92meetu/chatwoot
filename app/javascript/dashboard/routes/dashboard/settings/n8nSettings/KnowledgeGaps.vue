/* eslint-disable @intlify/vue-i18n/no-dynamic-keys */
<script setup>
import { computed, onMounted, ref } from 'vue';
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
const page = ref(1);
const recordToDelete = ref(null);
const showDeleteConfirmation = ref(false);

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
]);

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
    const { data } = await n8nAiUnansweredQueriesAPI.get({
      status: statusFilter.value === 'all' ? undefined : statusFilter.value,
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

onMounted(fetchRecords);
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
          <label class="flex items-center gap-2 text-xs text-n-slate-11">
            {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.STATUS_FILTER') }}
            <select
              v-model="statusFilter"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              @change="fetchRecords()"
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
        </template>
      </BaseSettingsHeader>
    </template>

    <template #body>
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
            </BaseTableCell>

            <BaseTableCell align="end" class="align-top">
              <div class="flex justify-end gap-2">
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
