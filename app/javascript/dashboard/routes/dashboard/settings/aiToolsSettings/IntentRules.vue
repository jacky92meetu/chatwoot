/* eslint-disable no-use-before-define */
<script setup>
/* eslint-disable no-use-before-define */
import { computed, onActivated, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useAccount } from 'dashboard/composables/useAccount';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import {
  BaseTable,
  BaseTableCell,
  BaseTableRow,
} from 'dashboard/components-next/table';
import { aiToolsAiIntentRulesAPI } from 'dashboard/api/aiToolsSettings';
import SettingsLayout from '../SettingsLayout.vue';
import ListPaginationFooter from './ListPaginationFooter.vue';
import { useListPagination } from 'dashboard/composables/useListPagination';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import QuotaPanel from './QuotaPanel.vue';
import { notifyAiUsageChanged } from './usageEvents';
import BulkActionBar from './BulkActionBar.vue';
import { useAiSettingsUpdates } from './useAiSettingsUpdates';
import { useBulkSelection } from './useBulkSelection';
import AiDisabledNotice from './AiDisabledNotice.vue';

const { t } = useI18n();
const { currentAccount } = useAccount();
const aiDisabled = computed(() => currentAccount.value?.ai_enabled === false);

const KEYWORD_PREVIEW = 6;

const records = ref([]);
const {
  apply: applyRecord,
  remove: removeRecords,
  patchMany,
} = useAiSettingsUpdates(records);
const { selectedIds, selectedCount, isSelected, toggle, selectAll, clear } =
  useBulkSelection();
const bulkBusy = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);
const searchQuery = ref('');
const editing = ref(null);
const showForm = ref(false);
const form = ref({
  name: '',
  description: '',
  keywordsText: '',
  reply: '',
  is_active: true,
});
const recordToDelete = ref(null);
const showDeleteConfirmation = ref(false);

const headers = computed(() => [
  '',
  t('AI_TOOLS_SETTINGS.INTENTS.COLUMNS.NAME'),
  t('AI_TOOLS_SETTINGS.INTENTS.COLUMNS.DESCRIPTION'),
  t('AI_TOOLS_SETTINGS.INTENTS.COLUMNS.KEYWORDS'),
  t('AI_TOOLS_SETTINGS.INTENTS.COLUMNS.STATUS'),
  t('AI_TOOLS_SETTINGS.INTENTS.COLUMNS.ACTIONS'),
]);

const filteredRecords = computed(() => {
  const query = searchQuery.value.trim().toLowerCase();
  if (!query) return records.value;
  return records.value.filter(record =>
    [record.name, record.description, ...(record.keywords || [])]
      .filter(Boolean)
      .some(value => value.toLowerCase().includes(query))
  );
});

const { page, perPage, totalItems, pagedItems } = useListPagination(
  filteredRecords,
  'ai_settings'
);
watch(searchQuery, () => {
  page.value = 1;
});

const allVisibleSelected = computed(
  () =>
    pagedItems.value.length > 0 &&
    pagedItems.value.every(record => isSelected(record.id))
);
const bulkActions = computed(() => [
  {
    key: 'activate',
    label: 'AI_TOOLS_SETTINGS.ACTIVE',
    icon: 'i-lucide-check',
  },
  {
    key: 'deactivate',
    label: 'AI_TOOLS_SETTINGS.INACTIVE',
    icon: 'i-lucide-eye-off',
  },
  {
    key: 'delete',
    label: 'AI_TOOLS_SETTINGS.DELETE',
    icon: 'i-woot-bin',
    danger: true,
  },
]);

const apiError = error => {
  const data = error?.response?.data;
  if (Array.isArray(data?.errors)) return data.errors.join(', ');
  return data?.message || data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');
};

const keywordPreview = record => {
  const list = record.keywords || [];
  const shown = list.slice(0, KEYWORD_PREVIEW).join(', ');
  return list.length > KEYWORD_PREVIEW
    ? `${shown} +${list.length - KEYWORD_PREVIEW}`
    : shown || '—';
};

const toggleVisible = () => {
  if (allVisibleSelected.value) clear();
  else selectAll(records.value.map(record => record.id));
};
const runBulk = async action => {
  if (
    action === 'delete' &&
    !window.confirm(
      t('AI_TOOLS_SETTINGS.BULK.CONFIRM_DELETE', { count: selectedCount.value })
    )
  )
    return;
  bulkBusy.value = true;
  try {
    const { data } = await aiToolsAiIntentRulesAPI.bulk({
      bulk_action: action,
      ids: selectedIds.value,
    });
    if (action === 'delete') {
      removeRecords(data.ids || selectedIds.value);
      notifyAiUsageChanged();
    } else
      patchMany(data.ids || selectedIds.value, {
        is_active: action === 'activate',
      });
    clear();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    bulkBusy.value = false;
  }
};

const fetchRecords = async ({ silent = false } = {}) => {
  if (!silent) isLoading.value = true;
  try {
    const { data } = await aiToolsAiIntentRulesAPI.get();
    records.value = data;
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const openForm = record => {
  editing.value = record;
  form.value = {
    name: record?.name || '',
    description: record?.description || '',
    keywordsText: (record?.keywords || []).join('\n'),
    reply: record?.reply || '',
    is_active: record ? record.is_active : true,
  };
  showForm.value = true;
};

const closeForm = () => {
  showForm.value = false;
  editing.value = null;
};

const togglingId = ref(null);

const toggleActive = async record => {
  togglingId.value = record.id;
  try {
    const { data } = await aiToolsAiIntentRulesAPI.update(record.id, {
      ai_tools_ai_intent_rule: { is_active: !record.is_active },
    });
    applyRecord(data);
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    togglingId.value = null;
  }
};

const save = async () => {
  isSaving.value = true;
  const payload = {
    ai_tools_ai_intent_rule: {
      name: form.value.name.trim(),
      description: form.value.description,
      keywords: form.value.keywordsText.split('\n'),
      reply: form.value.reply,
      is_active: form.value.is_active,
    },
  };
  try {
    if (editing.value) {
      await aiToolsAiIntentRulesAPI.update(editing.value.id, payload);
    } else {
      await aiToolsAiIntentRulesAPI.create(payload);
    }
    useAlert(t('AI_TOOLS_SETTINGS.API.UPDATE_SUCCESS'));
    closeForm();
    notifyAiUsageChanged();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

const requestDelete = record => {
  recordToDelete.value = record;
  showDeleteConfirmation.value = true;
};

const closeDelete = () => {
  showDeleteConfirmation.value = false;
  recordToDelete.value = null;
};

const deleteRecord = async () => {
  try {
    const removedId = recordToDelete.value.id;
    await aiToolsAiIntentRulesAPI.delete(removedId);
    removeRecords([removedId]);
    notifyAiUsageChanged();
    useAlert(t('AI_TOOLS_SETTINGS.API.DELETE_SUCCESS'));
    closeDelete();
  } catch (error) {
    useAlert(apiError(error));
  }
};

onMounted(fetchRecords);
let hasActivatedOnce = false;
// The settings wrapper keeps pages alive, so reload on re-entry to pick up rules created elsewhere.
onActivated(() => {
  if (!hasActivatedOnce) {
    hasActivatedOnce = true;
    return;
  }
  fetchRecords({ silent: true });
});
</script>

<template>
  <SettingsLayout
    :class="{ 'ai-disabled': aiDisabled }"
    :is-loading="isLoading"
    :loading-message="t('AI_TOOLS_SETTINGS.LOADING')"
    :no-records-found="!isLoading && !records.length"
    :no-records-message="t('AI_TOOLS_SETTINGS.NO_RECORDS')"
  >
    <template #header>
      <AiDisabledNotice />
      <BaseSettingsHeader
        v-model:search-query="searchQuery"
        :title="t('AI_TOOLS_SETTINGS.INTENTS.TITLE')"
        :description="t('AI_TOOLS_SETTINGS.INTENTS.DESCRIPTION')"
        :link-text="t('AI_TOOLS_SETTINGS.INTENTS.LEARN_MORE')"
        :search-placeholder="t('AI_TOOLS_SETTINGS.SEARCH')"
        feature-name="ai_keyword_rules"
      >
        <template #after-description>
          <QuotaPanel :keys="['keyword_rules']" :show-ai-usage="false" />
        </template>
        <template #count>
          <span class="text-body-main text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.COUNT', { count: records.length }) }}
          </span>
        </template>
        <template #actions>
          <Button
            size="sm"
            icon="i-lucide-plus"
            :label="t('AI_TOOLS_SETTINGS.INTENTS.ADD')"
            @click="openForm(null)"
          />
        </template>
      </BaseSettingsHeader>
    </template>

    <template #body>
      <BulkActionBar
        :count="selectedCount"
        :actions="bulkActions"
        :busy="bulkBusy"
        @action="runBulk"
        @clear="clear"
      />
      <BaseTable
        :headers="headers"
        :items="pagedItems"
        :no-data-message="t('AI_TOOLS_SETTINGS.NO_RESULTS')"
      >
        <template #header-0>
          <input
            type="checkbox"
            :checked="allVisibleSelected"
            @change="toggleVisible"
          />
        </template>
        <template #row="{ items }">
          <BaseTableRow
            v-for="record in items"
            :key="record.id"
            :item="record"
            class="cursor-pointer"
            @click="openForm(record)"
          >
            <BaseTableCell class="align-top">
              <input
                type="checkbox"
                :checked="isSelected(record.id)"
                @click.stop
                @change="toggle(record.id)"
              />
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <span class="text-sm font-medium text-n-slate-12">
                {{ record.name }}
              </span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <span class="text-sm text-n-slate-11">
                {{ record.description || '—' }}
              </span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <span class="text-xs text-n-slate-11 [overflow-wrap:anywhere]">
                {{ keywordPreview(record) }}
              </span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <button
                v-tooltip.top="t('AI_TOOLS_SETTINGS.TOGGLE_HINT')"
                type="button"
                :disabled="togglingId === record.id"
                class="inline-flex cursor-pointer hover:opacity-80 disabled:opacity-50 px-2 py-0.5 text-xs font-medium rounded-md"
                :class="
                  record.is_active
                    ? 'bg-n-teal-3 text-n-teal-11'
                    : 'bg-n-slate-3 text-n-slate-11'
                "
                @click.stop="toggleActive(record)"
              >
                {{
                  record.is_active
                    ? t('AI_TOOLS_SETTINGS.ACTIVE')
                    : t('AI_TOOLS_SETTINGS.INACTIVE')
                }}
              </button>
            </BaseTableCell>
            <BaseTableCell align="end" class="align-top">
              <div class="flex justify-end gap-2" @click.stop>
                <Button
                  icon="i-lucide-pencil"
                  slate
                  sm
                  @click="openForm(record)"
                />
                <Button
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
      <ListPaginationFooter
        v-model:page="page"
        v-model:per-page="perPage"
        :total-items="totalItems"
      />
    </template>
  </SettingsLayout>

  <woot-modal :show="showForm" contained :on-close="closeForm">
    <div class="flex flex-col self-start w-full gap-4 p-6">
      <woot-modal-header
        class="!px-0 !pt-0"
        :header-title="
          editing
            ? t('AI_TOOLS_SETTINGS.INTENTS.EDIT_TITLE')
            : t('AI_TOOLS_SETTINGS.INTENTS.ADD')
        "
        :header-content="t('AI_TOOLS_SETTINGS.INTENTS.MATCH_HELP')"
      />
      <Input
        v-model="form.name"
        :label="t('AI_TOOLS_SETTINGS.INTENTS.COLUMNS.NAME')"
        :placeholder="t('AI_TOOLS_SETTINGS.INTENTS.NAME_HINT')"
      />
      <Input
        v-model="form.description"
        :label="t('AI_TOOLS_SETTINGS.INTENTS.COLUMNS.DESCRIPTION')"
        :message="t('AI_TOOLS_SETTINGS.INTENTS.DESCRIPTION_HINT')"
        message-type="info"
      />
      <TextArea
        v-model="form.reply"
        :label="t('AI_TOOLS_SETTINGS.INTENTS.REPLY_LABEL')"
        :placeholder="t('AI_TOOLS_SETTINGS.INTENTS.REPLY_HINT')"
        auto-height
        min-height="5rem"
        max-height="12rem"
      />
      <TextArea
        v-model="form.keywordsText"
        :label="t('AI_TOOLS_SETTINGS.INTENTS.KEYWORDS_LABEL')"
        auto-height
        min-height="8rem"
        max-height="16rem"
      />
      <div class="flex items-start justify-between gap-4">
        <p class="mb-0 text-sm font-medium text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.INTENTS.ACTIVE_LABEL') }}
        </p>
        <Switch v-model="form.is_active" />
      </div>
      <div class="flex justify-end gap-2 pt-1">
        <Button
          faded
          slate
          :label="t('AI_TOOLS_SETTINGS.INTENTS.CANCEL')"
          @click="closeForm"
        />
        <Button
          :label="t('AI_TOOLS_SETTINGS.INTENTS.SAVE')"
          :is-loading="isSaving"
          :disabled="!form.name.trim()"
          @click="save"
        />
      </div>
    </div>
  </woot-modal>

  <woot-delete-modal
    v-model:show="showDeleteConfirmation"
    :on-close="closeDelete"
    :on-confirm="deleteRecord"
    :title="t('AI_TOOLS_SETTINGS.INTENTS.DELETE_TITLE')"
    :message="t('AI_TOOLS_SETTINGS.INTENTS.DELETE_MESSAGE')"
    :message-value="recordToDelete?.name || ''"
    :confirm-text="t('AI_TOOLS_SETTINGS.INTENTS.DELETE')"
    :reject-text="t('AI_TOOLS_SETTINGS.INTENTS.CANCEL')"
  />
</template>
