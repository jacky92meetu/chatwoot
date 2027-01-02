/* eslint-disable no-use-before-define */
<script setup>
/* eslint-disable no-use-before-define */
/* eslint-disable @intlify/vue-i18n/no-dynamic-keys */
/* eslint-disable no-use-before-define */
import { computed, onMounted, ref, watch } from 'vue';
import { useRoute } from 'vue-router';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useAccount } from 'dashboard/composables/useAccount';

import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import SettingsLayout from '../SettingsLayout.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import {
  BaseTable,
  BaseTableCell,
  BaseTableRow,
} from 'dashboard/components-next/table';
import AiToolsSettingForm from './AiToolsSettingForm.vue';
import GlobalVarForm from './GlobalVarForm.vue';
import SpokeConfigForm from './SpokeConfigForm.vue';
import SpokeImportPanel from './SpokeImportPanel.vue';
import SpokeVerifyPanel from './SpokeVerifyPanel.vue';
import {
  aiToolsRagSourcesAPI,
  aiToolsSpokeConfigsAPI,
} from 'dashboard/api/aiToolsSettings';
import QuotaPanel from './QuotaPanel.vue';
import PackageLimitPanel from './PackageLimitPanel.vue';
import OpenRouterKeyPanel from './OpenRouterKeyPanel.vue';
import AiCachePanel from './AiCachePanel.vue';
import GapFeaturePanel from './GapFeaturePanel.vue';
import ModelProvidersPanel from './ModelProvidersPanel.vue';
import RagSettingsPanel from './RagSettingsPanel.vue';
import RagUploadPanel from './RagUploadPanel.vue';
import SpokeSettingsPanel from './SpokeSettingsPanel.vue';
import HumanTakeoverPanel from './HumanTakeoverPanel.vue';
import SpokeAllowedHostsPanel from './SpokeAllowedHostsPanel.vue';
import PlaygroundLimitPanel from './PlaygroundLimitPanel.vue';
import PiiGuardPanel from './PiiGuardPanel.vue';
import AiOnlyModePanel from './AiOnlyModePanel.vue';
import AssistantSettingsPanel from './AssistantSettingsPanel.vue';
import RagIndexPanel from './RagIndexPanel.vue';
import AiSettingsPanel from './AiSettingsPanel.vue';
import AiHubPanels from './AiHubPanels.vue';
import AiDisabledNotice from './AiDisabledNotice.vue';
import GapFaqEntriesModal from './GapFaqEntriesModal.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import { RESOURCE_CONFIGS } from './resourceConfig';
import BulkActionBar from './BulkActionBar.vue';
import { useAiSettingsUpdates } from './useAiSettingsUpdates';
import { useBulkSelection } from './useBulkSelection';

import ListPaginationFooter from './ListPaginationFooter.vue';
import { useListPagination } from 'dashboard/composables/useListPagination';

const props = defineProps({
  resource: {
    type: String,
    default: null,
  },
  showUsageDateFilter: {
    type: Boolean,
    default: false,
  },
});

const route = props.resource ? null : useRoute();
const { t } = useI18n();
const { currentAccount } = useAccount();

const initialKey = props.resource || route?.meta?.aiToolsResource || '';
// Kept-alive instances still see route changes; ignore routes that are not ai_tools resources.
const resourceKey = ref(initialKey);
if (route) {
  watch(
    () => route.meta?.aiToolsResource,
    key => {
      if (key) resourceKey.value = key;
    }
  );
}
const resourceConfig = computed(() => RESOURCE_CONFIGS[resourceKey.value]);
const records = ref([]);
const { remove: removeRecords, patchMany } = useAiSettingsUpdates(records);
const { selectedIds, selectedCount, isSelected, toggle, selectAll, clear } =
  useBulkSelection();
const bulkBusy = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);
const searchQuery = ref('');
const configTypeFilter = ref('all');
const spokeSourceFilter = ref('all');
const spokeImportFilter = ref('all');
const spokeStatusFilter = ref('active');
const testingId = ref(null);
const togglingId = ref(null);
const selectedRecord = ref(null);
const recordToDelete = ref(null);
const showForm = ref(false);
const showGapEntries = ref(false);
const importPanel = ref(null);
const quotaPanel = ref(null);
const showDeleteConfirmation = ref(false);
const uploadMaxBytes = ref(null);
const uploadPanel = ref(null);

const isHubConfigs = computed(() => resourceKey.value === 'hubConfigs');
const aiDisabled = computed(
  () => !isHubConfigs.value && currentAccount.value?.ai_enabled === false
);
const isSpokeConfigs = computed(() => resourceKey.value === 'spokeConfigs');
const isGlobalVars = computed(() => resourceKey.value === 'globalVars');
const isRag = computed(() => resourceKey.value === 'ragSources');
const activeGlobalTab = ref(0);
const globalSettingTabs = computed(() => [
  { key: 'assistant', label: t('AI_TOOLS_SETTINGS.TABS.ASSISTANT_SAFETY') },
  { key: 'gaps', label: t('AI_TOOLS_SETTINGS.TABS.GAPS_REPLY_SUGGESTION') },
  { key: 'variables', label: t('AI_TOOLS_SETTINGS.TABS.GLOBAL_VARIABLES') },
]);
const activeGlobalKey = computed(
  () => globalSettingTabs.value[activeGlobalTab.value]?.key || 'assistant'
);
const activeRagTab = ref(0);
const ragTabs = computed(() => [
  { key: 'sources', label: t('AI_TOOLS_SETTINGS.RAG.TABS.SOURCES') },
  { key: 'indexing', label: t('AI_TOOLS_SETTINGS.RAG.TABS.INDEXING') },
  { key: 'history', label: t('AI_TOOLS_SETTINGS.RAG.TABS.HISTORY') },
]);
const activeRagKey = computed(() => ragTabs.value[activeRagTab.value].key);
const showRagTab = key => {
  activeRagTab.value = ragTabs.value.findIndex(item => item.key === key);
};
const showList = computed(() => {
  if (isGlobalVars.value) return activeGlobalKey.value === 'variables';
  if (isRag.value) return activeRagKey.value === 'sources';
  return true;
});
const onGlobalTabChange = tab => {
  const index = globalSettingTabs.value.findIndex(item => item.key === tab.key);
  if (index !== -1) activeGlobalTab.value = index;
};
const canCreate = computed(() => !isHubConfigs.value);
const canDelete = computed(() => !isHubConfigs.value);

const CONFIG_TYPE_LABELS = {
  intent: 'Intents',
  spoke: 'Spokes',
  model: 'Models',
  message: 'Messages',
  instruction: 'Instructions',
  report: 'Reports',
  rag_engine: 'RAG engine',
  setting: 'Settings',
};
const configTypeLabel = type => CONFIG_TYPE_LABELS[type] || type || '—';
const configTypeOptions = computed(() => {
  const types = [...new Set(records.value.map(record => record.config_type))];
  return [
    { value: 'all', label: 'All types' },
    ...types.map(type => ({ value: type, label: configTypeLabel(type) })),
  ];
});

const importOptions = computed(() => {
  const seen = new Map();
  records.value.forEach(record => {
    if (record.import_id && !seen.has(record.import_id)) {
      seen.set(record.import_id, record.import_name || record.import_id);
    }
  });
  return [...seen.entries()].map(([value, label]) => ({ value, label }));
});

const filteredRecords = computed(() => {
  const query = searchQuery.value.trim().toLowerCase();
  return records.value.filter(record => {
    if (
      isHubConfigs.value &&
      configTypeFilter.value !== 'all' &&
      record.config_type !== configTypeFilter.value
    ) {
      return false;
    }
    if (isSpokeConfigs.value) {
      if (spokeSourceFilter.value === 'manual' && record.source !== 'manual') {
        return false;
      }
      if (
        spokeSourceFilter.value === 'imported' &&
        (!record.source || record.source === 'manual')
      ) {
        return false;
      }
      if (
        spokeStatusFilter.value !== 'all' &&
        record.status !== spokeStatusFilter.value
      ) {
        return false;
      }
      if (
        spokeImportFilter.value !== 'all' &&
        record.import_id !== spokeImportFilter.value
      ) {
        return false;
      }
    }
    if (!query) return true;
    return JSON.stringify(record).toLowerCase().includes(query);
  });
});

const { page, perPage, totalItems, pagedItems } = useListPagination(
  filteredRecords,
  'ai_settings'
);
watch(
  [
    resourceKey,
    searchQuery,
    configTypeFilter,
    spokeSourceFilter,
    spokeImportFilter,
    spokeStatusFilter,
  ],
  () => {
    page.value = 1;
  }
);

const tableHeaders = computed(() => [
  '',
  ...resourceConfig.value.columns.map(column => t(column.label)),
  t('AI_TOOLS_SETTINGS.FIELDS.ACTIONS'),
]);

const apiErrorMessage = error => {
  if (error?.response?.status === 413)
    return t('AI_TOOLS_SETTINGS.API.PAYLOAD_TOO_LARGE');
  const data = error?.response?.data;
  if (Array.isArray(data?.errors)) return data.errors.join(', ');
  return data?.message || data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');
};

const fetchUploadLimits = async () => {
  if (!isRag.value) {
    uploadMaxBytes.value = null;
    return;
  }
  try {
    const { data } = await aiToolsRagSourcesAPI.getUploadLimits();
    uploadMaxBytes.value = data.local_upload?.max_file_bytes || null;
  } catch {
    uploadMaxBytes.value = null;
  }
};

const fetchRecords = async ({ silent = false } = {}) => {
  const key = resourceKey.value;
  const config = RESOURCE_CONFIGS[key];
  if (key === 'hubConfigs') {
    records.value = [];
    isLoading.value = false;
    return;
  }
  if (!silent) isLoading.value = true;
  try {
    const response = await config.api.get();
    if (resourceKey.value !== key) return;
    records.value = response.data;
    if (key === 'spokeConfigs') quotaPanel.value?.refresh();
  } catch (error) {
    if (resourceKey.value !== key) return;
    useAlert(apiErrorMessage(error));
  } finally {
    if (resourceKey.value === key) isLoading.value = false;
  }
};

const allVisibleSelected = computed(
  () =>
    pagedItems.value.length > 0 &&
    pagedItems.value.every(record => isSelected(record.id))
);
const bulkActions = computed(() => {
  const actions = [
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
  ];
  if (canDelete.value)
    actions.push({
      key: 'delete',
      label: 'AI_TOOLS_SETTINGS.DELETE',
      icon: 'i-woot-bin',
      danger: true,
    });
  return actions;
});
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
    const { data } = await resourceConfig.value.api.bulk({
      bulk_action: action,
      ids: selectedIds.value,
    });
    if (action === 'delete') removeRecords(data.ids || selectedIds.value);
    else
      patchMany(data.ids || selectedIds.value, {
        is_active: action === 'activate',
      });
    clear();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiErrorMessage(error));
  } finally {
    bulkBusy.value = false;
  }
};

const spokeStatusCount = status =>
  status === 'all'
    ? records.value.length
    : records.value.filter(record => record.status === status).length;

const pendingSpokeCount = computed(() => spokeStatusCount('pending'));

const spokeStatusClass = status =>
  ({
    active: 'bg-n-teal-3 text-n-teal-11',
    pending: 'bg-n-amber-3 text-n-amber-11',
  })[status] || 'bg-n-slate-3 text-n-slate-11';

const spokeStatusLabel = status =>
  ({
    active: 'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.STATUS.BADGE_ACTIVE',
    pending: 'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.STATUS.BADGE_PENDING',
  })[status] || 'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.STATUS.BADGE_DISABLED';

// Runs the saved API once. APIs that need test values are opened in the form instead.
const testSpoke = async record => {
  testingId.value = record.id;
  try {
    const { data } = await aiToolsSpokeConfigsAPI.verify(record.id);
    if (data.ok) {
      useAlert(
        t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.LIST_PASSED', {
          name: record.name,
        })
      );
    } else if (data.missing?.length) {
      useAlert(
        t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.LIST_NEEDS_INPUT', {
          name: record.name,
        })
      );
      // eslint-disable-next-line no-use-before-define
      openEditForm(record);
    } else {
      useAlert(
        t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.FAILED', { error: data.error })
      );
    }
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiErrorMessage(error));
  } finally {
    testingId.value = null;
  }
};

const openCreateForm = () => {
  selectedRecord.value = null;
  showForm.value = true;
};

const openEditForm = record => {
  selectedRecord.value = record;
  showForm.value = true;
};

const closeForm = () => {
  showForm.value = false;
  selectedRecord.value = null;
};

const saveRecord = async values => {
  isSaving.value = true;
  const config = resourceConfig.value;
  const payload = { [config.paramKey]: values };

  try {
    const { data } = selectedRecord.value
      ? await config.api.update(selectedRecord.value.id, payload)
      : await config.api.create(payload);
    let messageKey = 'AI_TOOLS_SETTINGS.API.CREATE_SUCCESS';
    if (data?.upload) messageKey = 'AI_TOOLS_SETTINGS.RAG_UPLOAD.QUEUED';
    else if (selectedRecord.value)
      messageKey = 'AI_TOOLS_SETTINGS.API.UPDATE_SUCCESS';
    if (data?.sources?.length)
      useAlert(
        t('AI_TOOLS_SETTINGS.RAG_UPLOAD.QUEUED_MANY', {
          count: data.sources.length,
        })
      );
    else useAlert(t(messageKey));
    closeForm();
    await fetchRecords({ silent: true });
    if (isRag.value) {
      uploadPanel.value?.refresh();
      // Upload progress lives on the Indexing tab.
      if (data?.upload || data?.sources?.length) showRagTab('indexing');
    }
  } catch (error) {
    useAlert(apiErrorMessage(error));
  } finally {
    isSaving.value = false;
  }
};

const TOGGLE_KEYS = ['is_active', 'enabled', 'reindex_enabled'];

const isToggleColumn = (column, record) =>
  column.type === 'spokeStatus' ||
  (column.type === 'boolean' &&
    TOGGLE_KEYS.includes(column.key) &&
    !(column.key === 'reindex_enabled' && record?.source_type === 'file'));

const toggleKey = column =>
  column.type === 'spokeStatus' ? 'is_active' : column.key;

const toggleRecord = async (record, column) => {
  const key = toggleKey(column);
  const config = resourceConfig.value;
  togglingId.value = record.id;
  try {
    const { data } = await config.api.update(record.id, {
      [config.paramKey]: { [key]: !record[key] },
    });
    const index = records.value.findIndex(item => item.id === record.id);
    if (index !== -1) {
      records.value[index] =
        data && typeof data === 'object' && data.id
          ? { ...records.value[index], ...data }
          : { ...records.value[index], [key]: !record[key] };
    }
  } catch (error) {
    useAlert(apiErrorMessage(error));
  } finally {
    togglingId.value = null;
  }
};

const requestDelete = record => {
  recordToDelete.value = record;
  showDeleteConfirmation.value = true;
};

const closeDeleteConfirmation = () => {
  showDeleteConfirmation.value = false;
};

const deleteRecord = async () => {
  try {
    await resourceConfig.value.api.delete(recordToDelete.value.id);
    await fetchRecords({ silent: true });
    useAlert(t('AI_TOOLS_SETTINGS.API.DELETE_SUCCESS'));
  } catch (error) {
    useAlert(apiErrorMessage(error));
  } finally {
    closeDeleteConfirmation();
    recordToDelete.value = null;
  }
};

const formatJson = value => {
  if (value === null || value === undefined) return '—';
  if (typeof value !== 'object') return String(value);
  return JSON.stringify(value, null, 2);
};

const SECRET_SETTING_NAME = /(apikey|api_key|secret|token)/i;

const sourceTypeLabel = type =>
  ({
    website: 'Website',
    url: 'Cloud document / URL',
    file: 'Local text file',
  })[type] ||
  type ||
  '—';

const displayValue = (record, column) => {
  if (column.key === 'config_type') return configTypeLabel(record.config_type);
  if (column.key === 'source') {
    return record.source === 'manual'
      ? 'Manual'
      : `Imported: ${record.import_name || record.source}`;
  }
  if (column.type === 'freeValue') {
    if (record.is_secret) return '••••••••';
    const value = record[column.key];
    if (value === null || value === undefined) return '—';
    return typeof value === 'string' ? value : formatJson(value);
  }
  if (column.key === 'source_type') {
    return record.virtual_source
      ? t('AI_TOOLS_SETTINGS.RAG.GAP_SOURCE_TYPE')
      : sourceTypeLabel(record.source_type);
  }
  if (
    (column.type === 'effectiveJson' || column.type === 'json') &&
    record.config_type === 'setting' &&
    SECRET_SETTING_NAME.test(record.name || '')
  ) {
    return '••••••••';
  }
  if (column.type === 'effectiveJson') {
    return formatJson(record.value ?? record.default_value);
  }
  if (column.type === 'secretJson' && record.is_secret) {
    return '••••••••';
  }
  if (column.type === 'json') return formatJson(record[column.key]);
  if (column.type === 'text') return record[column.key] || '—';
  if (column.type === 'datetime') {
    return record[column.key]
      ? new Date(record[column.key]).toLocaleString()
      : '—';
  }
  return record[column.key] ?? '—';
};

const booleanLabel = (record, column) => {
  if (column.key === 'is_secret') {
    return record[column.key]
      ? 'AI_TOOLS_SETTINGS.YES'
      : 'AI_TOOLS_SETTINGS.NO';
  }

  return record[column.key]
    ? 'AI_TOOLS_SETTINGS.ACTIVE'
    : 'AI_TOOLS_SETTINGS.INACTIVE';
};

watch(resourceKey, () => {
  fetchRecords();
  fetchUploadLimits();
});

onMounted(() => {
  fetchRecords();
  fetchUploadLimits();
});
</script>

<template>
  <AiHubPanels v-if="isHubConfigs" :show-date-filter="showUsageDateFilter" />
  <SettingsLayout
    v-else
    :class="{ 'ai-disabled': aiDisabled }"
    :is-loading="isLoading"
    :loading-message="t('AI_TOOLS_SETTINGS.LOADING')"
    :no-records-found="showList && !isLoading && !records.length"
    :no-records-message="t('AI_TOOLS_SETTINGS.NO_RECORDS')"
  >
    <template #header>
      <OpenRouterKeyPanel
        v-if="
          resourceConfig.showOpenRouter &&
          resourceConfig.panel !== 'rag' &&
          !isHubConfigs
        "
        @saved="fetchRecords"
      />
      <ModelProvidersPanel v-if="isHubConfigs" />
      <RagSettingsPanel v-if="isHubConfigs" />
      <PackageLimitPanel v-if="isHubConfigs" />
      <AiCachePanel v-if="isHubConfigs" />
      <SpokeSettingsPanel v-if="isHubConfigs" />
      <HumanTakeoverPanel v-if="isHubConfigs" />
      <PlaygroundLimitPanel v-if="isHubConfigs" />
      <GapFeaturePanel v-if="isHubConfigs" />
      <AiOnlyModePanel v-if="isHubConfigs" />
      <AiDisabledNotice />
      <BaseSettingsHeader
        v-model:search-query="searchQuery"
        :title="t(resourceConfig.title)"
        :description="t(resourceConfig.description)"
        :link-text="resourceConfig.learnMore ? t(resourceConfig.learnMore) : ''"
        :feature-name="resourceConfig.helpFeature || ''"
        :search-placeholder="
          isSpokeConfigs || !showList ? '' : t('AI_TOOLS_SETTINGS.SEARCH')
        "
      >
        <template v-if="showList" #count>
          <span class="text-body-main text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.COUNT', { count: records.length }) }}
          </span>
        </template>
        <template v-if="showList" #actions>
          <Button
            v-if="isSpokeConfigs"
            size="sm"
            faded
            icon="i-lucide-link"
            :label="t('AI_TOOLS_SETTINGS.IMPORTS.ADD')"
            @click="importPanel?.openForm()"
          />
          <Button
            v-if="canCreate"
            size="sm"
            icon="i-lucide-plus"
            :label="
              t('AI_TOOLS_SETTINGS.ADD', {
                resource: t(resourceConfig.singular),
              })
            "
            @click="openCreateForm"
          />
        </template>
        <template #after-description>
          <QuotaPanel
            v-if="isSpokeConfigs"
            ref="quotaPanel"
            :keys="['spokes']"
            show-describe
          />
          <QuotaPanel
            v-if="isRag"
            :keys="['rag_sources', 'rag_pages']"
            :show-ai-usage="false"
            show-rag-usage
          />
          <TabBar
            v-if="isRag"
            class="shrink-0"
            :tabs="ragTabs"
            :initial-active-tab="activeRagTab"
            @tab-changed="tab => showRagTab(tab.key)"
          />
          <template v-if="isGlobalVars">
            <TabBar
              class="mb-3"
              :tabs="globalSettingTabs"
              :initial-active-tab="activeGlobalTab"
              @tab-changed="onGlobalTabChange"
            />
            <div v-show="activeGlobalKey === 'assistant'">
              <AssistantSettingsPanel />
              <PiiGuardPanel />
              <AiOnlyModePanel />
            </div>
            <div v-show="activeGlobalKey === 'gaps'">
              <AiSettingsPanel />
              <AiCachePanel />
            </div>
          </template>
        </template>
      </BaseSettingsHeader>
    </template>

    <template #preBody>
      <SpokeAllowedHostsPanel v-if="isHubConfigs" @saved="fetchRecords" />

      <div
        v-if="isHubConfigs"
        class="flex flex-wrap items-end gap-3 p-4 mb-4 border rounded-xl border-n-weak"
      >
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.FIELDS.CONFIG_TYPE') }}
          <div class="relative">
            <select
              v-model="configTypeFilter"
              class="appearance-none bg-none w-full pl-3 py-2 pr-9 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            >
              <option
                v-for="option in configTypeOptions"
                :key="option.value"
                :value="option.value"
              >
                {{ option.label }}
              </option>
            </select>
            <span
              class="absolute inset-y-0 my-auto pointer-events-none right-3 i-lucide-chevron-down size-4 text-n-slate-11"
            />
          </div>
        </label>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.HUB_CONFIGS.FIXED_HINT') }}
        </p>
      </div>

      <div
        v-if="isSpokeConfigs"
        class="grid grid-cols-1 gap-3 p-4 mb-4 border sm:grid-cols-2 rounded-xl border-n-weak"
      >
        <Input
          v-model="searchQuery"
          :placeholder="t('AI_TOOLS_SETTINGS.SEARCH')"
          class="group min-w-0 sm:col-span-2 [&>input]:ltr:!pl-8 [&>input]:rtl:!pr-8"
          size="sm"
          type="search"
        >
          <template #prefix>
            <Icon
              icon="i-lucide-search"
              class="absolute top-1/2 -translate-y-1/2 text-n-slate-11 group-focus-within:text-n-brand size-3.5 ltr:left-2.5 rtl:right-2.5"
            />
          </template>
        </Input>
        <label class="flex flex-col min-w-0 gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.FIELDS.SOURCE') }}
          <div class="relative">
            <select
              v-model="spokeSourceFilter"
              class="bg-none block w-full min-w-0 py-2 pl-3 m-0 text-sm truncate rounded-lg appearance-none pr-9 outline outline-1 outline-n-weak bg-n-alpha-black2"
            >
              <option value="all">
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.ALL_SOURCES') }}
              </option>
              <option value="manual">
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.MANUAL') }}
              </option>
              <option value="imported">
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.IMPORTED') }}
              </option>
            </select>
            <span
              class="absolute -translate-y-1/2 pointer-events-none right-3 top-1/2 i-lucide-chevron-down size-4 text-n-slate-11"
            />
          </div>
        </label>
        <label class="flex flex-col min-w-0 gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.FIELDS.STATUS') }}
          <div class="relative">
            <select
              v-model="spokeStatusFilter"
              class="bg-none block w-full min-w-0 py-2 pl-3 m-0 text-sm truncate rounded-lg appearance-none pr-9 outline outline-1 outline-n-weak bg-n-alpha-black2"
            >
              <option
                v-for="status in ['all', 'active', 'pending', 'disabled']"
                :key="status"
                :value="status"
              >
                {{
                  t(
                    `AI_TOOLS_SETTINGS.SPOKE_CONFIGS.STATUS.${status === 'all' ? 'ALL' : status.toUpperCase()}`
                  )
                }}
                ({{ spokeStatusCount(status) }})
              </option>
            </select>
            <span
              class="absolute -translate-y-1/2 pointer-events-none right-3 top-1/2 i-lucide-chevron-down size-4 text-n-slate-11"
            />
          </div>
        </label>
        <label class="flex flex-col min-w-0 gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.IMPORT') }}
          <div class="relative">
            <select
              v-model="spokeImportFilter"
              class="bg-none block w-full min-w-0 py-2 pl-3 m-0 text-sm truncate rounded-lg appearance-none pr-9 outline outline-1 outline-n-weak bg-n-alpha-black2"
            >
              <option value="all">
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.ALL_IMPORTS') }}
              </option>
              <option
                v-for="option in importOptions"
                :key="option.value"
                :value="option.value"
              >
                {{ option.label }}
              </option>
            </select>
            <span
              class="absolute -translate-y-1/2 pointer-events-none right-3 top-1/2 i-lucide-chevron-down size-4 text-n-slate-11"
            />
          </div>
        </label>
      </div>

      <SpokeVerifyPanel
        v-if="isSpokeConfigs"
        :pending-count="pendingSpokeCount"
        @changed="fetchRecords({ silent: true })"
      />
      <SpokeImportPanel
        v-if="isSpokeConfigs"
        ref="importPanel"
        @changed="fetchRecords({ silent: true })"
      />

      <RagIndexPanel
        v-if="resourceConfig.panel === 'rag'"
        :view="activeRagKey"
        :has-sources="
          records.some(
            record => record.enabled && record.source_type !== 'file'
          )
        "
        :has-file-sources="
          records.some(record => record.source_type === 'file')
        "
        @finished="fetchRecords"
      />
      <RagUploadPanel
        v-if="isRag"
        ref="uploadPanel"
        :view="activeRagKey"
        @completed="fetchRecords({ silent: true })"
      />
    </template>

    <template #body>
      <template v-if="showList">
        <BulkActionBar
          :count="selectedCount"
          :actions="bulkActions"
          :busy="bulkBusy"
          @action="runBulk"
          @clear="clear"
        />
        <BaseTable
          :headers="tableHeaders"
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
            >
              <BaseTableCell class="align-top">
                <input
                  type="checkbox"
                  :checked="isSelected(record.id)"
                  @change="toggle(record.id)"
                />
              </BaseTableCell>
              <BaseTableCell
                v-for="column in resourceConfig.columns"
                :key="column.key"
                class="align-top"
              >
                <button
                  v-if="isToggleColumn(column, record)"
                  v-tooltip.top="t('AI_TOOLS_SETTINGS.TOGGLE_HINT')"
                  type="button"
                  class="inline-flex px-2 py-0.5 rounded-md text-xs font-medium cursor-pointer hover:opacity-80 disabled:opacity-50 disabled:cursor-wait"
                  :class="
                    column.type === 'spokeStatus'
                      ? spokeStatusClass(record.status)
                      : record[column.key]
                        ? 'bg-n-teal-3 text-n-teal-11'
                        : 'bg-n-slate-3 text-n-slate-11'
                  "
                  :disabled="togglingId === record.id"
                  @click="toggleRecord(record, column)"
                >
                  {{
                    column.type === 'spokeStatus'
                      ? t(spokeStatusLabel(record.status))
                      : t(booleanLabel(record, column))
                  }}
                </button>
                <span
                  v-else-if="
                    column.key === 'reindex_enabled' &&
                    record.source_type === 'file'
                  "
                  class="inline-flex px-2 py-0.5 rounded-md text-xs font-medium bg-n-slate-3 text-n-slate-11"
                >
                  —
                </span>
                <span
                  v-else-if="column.type === 'boolean'"
                  class="inline-flex px-2 py-0.5 rounded-md text-xs font-medium"
                  :class="
                    record[column.key]
                      ? 'bg-n-teal-3 text-n-teal-11'
                      : 'bg-n-slate-3 text-n-slate-11'
                  "
                >
                  {{ t(booleanLabel(record, column)) }}
                </span>
                <code
                  v-else-if="
                    column.type === 'json' ||
                    column.type === 'effectiveJson' ||
                    column.type === 'secretJson'
                  "
                  class="block text-xs whitespace-pre-wrap [overflow-wrap:anywhere] text-n-slate-11"
                >
                  {{ displayValue(record, column) }}
                </code>
                <span
                  v-else
                  class="block text-sm whitespace-pre-wrap [overflow-wrap:anywhere] text-n-slate-12"
                >
                  {{ displayValue(record, column) }}
                </span>
              </BaseTableCell>

              <BaseTableCell align="end" class="align-top">
                <div class="flex justify-end gap-2">
                  <Button
                    v-if="isSpokeConfigs && record.status !== 'disabled'"
                    :label="
                      t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.LIST_BUTTON')
                    "
                    :is-loading="testingId === record.id"
                    faded
                    slate
                    sm
                    @click="testSpoke(record)"
                  />
                  <Button
                    v-if="record.virtual_source"
                    v-tooltip.top="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.TITLE')"
                    icon="i-lucide-list"
                    slate
                    sm
                    @click="showGapEntries = true"
                  />
                  <Button
                    v-else
                    v-tooltip.top="t('AI_TOOLS_SETTINGS.EDIT')"
                    icon="i-woot-edit-pen"
                    slate
                    sm
                    @click="openEditForm(record)"
                  />
                  <Button
                    v-if="canDelete && !record.virtual_source"
                    v-tooltip.top="t('AI_TOOLS_SETTINGS.DELETE')"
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
    </template>
  </SettingsLayout>

  <woot-modal
    v-model:show="showForm"
    full-width
    contained
    :on-close="closeForm"
  >
    <SpokeConfigForm
      v-if="isSpokeConfigs"
      :record="selectedRecord"
      :is-saving="isSaving"
      @cancel="closeForm"
      @submit="saveRecord"
    />
    <GlobalVarForm
      v-else-if="isGlobalVars"
      :record="selectedRecord"
      :is-saving="isSaving"
      @cancel="closeForm"
      @submit="saveRecord"
    />
    <AiToolsSettingForm
      v-else
      :resource-config="resourceConfig"
      :record="selectedRecord"
      :is-saving="isSaving"
      :upload-max-bytes="uploadMaxBytes"
      @cancel="closeForm"
      @submit="saveRecord"
    />
  </woot-modal>

  <GapFaqEntriesModal
    v-model:show="showGapEntries"
    @changed="fetchRecords({ silent: true })"
  />

  <woot-delete-modal
    v-model:show="showDeleteConfirmation"
    :on-close="closeDeleteConfirmation"
    :on-confirm="deleteRecord"
    :title="t('AI_TOOLS_SETTINGS.DELETE_CONFIRM.TITLE')"
    :message="t('AI_TOOLS_SETTINGS.DELETE_CONFIRM.MESSAGE')"
    :message-value="recordToDelete?.name || ''"
    :confirm-text="t('AI_TOOLS_SETTINGS.DELETE_CONFIRM.YES')"
    :reject-text="t('AI_TOOLS_SETTINGS.DELETE_CONFIRM.NO')"
  />
</template>
