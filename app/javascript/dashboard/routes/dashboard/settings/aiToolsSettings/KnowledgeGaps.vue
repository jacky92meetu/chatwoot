/* eslint-disable no-use-before-define */ /* eslint-disable
@intlify/vue-i18n/no-dynamic-keys */
<script setup>
/* eslint-disable no-use-before-define */
/* eslint-disable vue/no-bare-strings-in-template */
/* eslint-disable no-nested-ternary */
import {
  computed,
  onActivated,
  onBeforeUnmount,
  onMounted,
  ref,
  watch,
} from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useAccount } from 'dashboard/composables/useAccount';
import { useMapGetter } from 'dashboard/composables/store';
import { useCountdown } from 'dashboard/composables/useCountdown';
import {
  readPageSize,
  savePageSize,
} from 'dashboard/composables/useListPagination';
import ListPaginationFooter from './ListPaginationFooter.vue';
import BulkActionBar from './BulkActionBar.vue';
import { useAiSettingsUpdates } from './useAiSettingsUpdates';
import { useBulkSelection } from './useBulkSelection';
import Button from 'dashboard/components-next/button/Button.vue';
import {
  BaseTable,
  BaseTableCell,
  BaseTableRow,
} from 'dashboard/components-next/table';
import {
  aiToolsAiIntentRulesAPI,
  aiToolsAiUnansweredQueriesAPI,
} from 'dashboard/api/aiToolsSettings';
import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import AiUsagePanel from './AiUsagePanel.vue';
import AiDisabledNotice from './AiDisabledNotice.vue';

const { t, te } = useI18n();
const { currentAccount } = useAccount();
const aiDisabled = computed(() => currentAccount.value?.ai_enabled === false);
const currentUser = useMapGetter('getCurrentUser');
const currentAccountId = useMapGetter('getCurrentAccountId');
const isSuperAdmin = computed(() => currentUser.value?.type === 'SuperAdmin');

const records = ref([]);
const {
  apply: applyRecord,
  remove: removeRecords,
  patchMany,
} = useAiSettingsUpdates(records);
const { selectedIds, selectedCount, isSelected, toggle, selectAll, clear } =
  useBulkSelection();
const bulkBusy = ref(false);
const selectAllMatching = ref(false);
const meta = ref({});
const isLoading = ref(false);
const updatingId = ref(null);
const searchQuery = ref('');
const statusFilter = ref('open');
const originFilter = ref('all');
const sortOrder = ref('latest');
const page = ref(1);
const perPage = ref(readPageSize('ai_settings'));
const changePage = value => {
  page.value = value;
  return refresh();
};
const recordToDelete = ref(null);
const showDeleteConfirmation = ref(false);
const gapSettings = ref({});
const feature = ref({
  gap_fix_enabled: true,
  gap_auto_fix_enabled: true,
  gap_auto_approve_enabled: false,
});
const reviewRecord = ref(null);
const isManualReview = ref(false);
const reviewQuestion = ref('');
const reviewAnswer = ref('');
const reviewUrl = ref('');
const isReviewBusy = ref(false);
const dataUrl = ref('');
const isStartingAnalyse = ref(false);
const spokeForm = ref({
  name: '',
  description: '',
  url: '',
  ai_output_instruction: '',
});
const spokeTest = ref(null);
const isTestingSpoke = ref(false);
const spokeTests = ref({ used: 0, limit: 0 });
const draftTests = ref({ used: 0, limit: 0 });
const draftTest = ref(null);
const isTestingDraft = ref(false);

const loadTestState = record => {
  const analysis = record.ai_analysis || {};
  draftTests.value = {
    used: record.test_counts?.draft ?? analysis.draft_tests ?? 0,
    limit: record.test_limits?.faq || 0,
  };
  draftTest.value = null;
  spokeTests.value = {
    used: analysis.spoke_tests || 0,
    limit: record.test_limits?.spoke || 0,
  };
};

const limitReached = tests => tests.limit > 0 && tests.used >= tests.limit;

const isSpokeReview = computed(
  () => !isManualReview.value && !!reviewRecord.value?.ai_analysis?.spoke_draft
);
let pollTimer = null;

const filteredRecords = computed(() => {
  const query = searchQuery.value.trim().toLowerCase();
  if (!query) return records.value;
  return records.value.filter(record =>
    [record.question, record.reason, record.source]
      .filter(Boolean)
      .some(value => value.toLowerCase().includes(query))
  );
});

const allVisibleSelected = computed(
  () =>
    records.value.length > 0 &&
    records.value.every(record => isSelected(record.id))
);
const effectiveSelectedCount = computed(() =>
  selectAllMatching.value ? meta.value.count || 0 : selectedCount.value
);
const bulkActions = computed(() => [
  {
    key: 'resolve',
    label: 'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.RESOLVE',
    icon: 'i-lucide-check',
  },
  {
    key: 'ignore',
    label: 'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.IGNORE',
    icon: 'i-lucide-eye-off',
  },
  {
    key: 'open',
    label: 'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.REOPEN',
    icon: 'i-lucide-rotate-ccw',
  },
  {
    key: 'delete',
    label: 'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.DELETE',
    icon: 'i-woot-bin',
    danger: true,
  },
]);
const matchesCurrentFilters = record => {
  const query = searchQuery.value.trim().toLowerCase();
  const status = statusFilter.value;
  if (status === 'suggested') {
    if (record.status !== 'open' || record.fix_status !== 'ready') return false;
  } else if (status !== 'all' && record.status !== status) return false;
  if (originFilter.value !== 'all' && record.origin !== originFilter.value)
    return false;
  return (
    !query ||
    [record.question, record.reason, record.source]
      .filter(Boolean)
      .some(value => value.toLowerCase().includes(query))
  );
};

const headers = computed(() => [
  '',
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.DATE'),
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.QUESTION'),
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.REASON'),
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.SOURCES'),
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.REPEATS'),
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.STATUS'),
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.COLUMNS.ACTIONS'),
]);

const statusOptions = computed(() => [
  { value: 'all', label: t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ALL_STATUSES') },
  ...['open', 'resolved', 'ignored'].map(status => ({
    value: status,
    label: t(`AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.STATUSES.${status}`),
  })),
  {
    value: 'suggested',
    label: t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SUGGESTED_FILTER', {
      count: meta.value.suggested_count || 0,
    }),
  },
]);

const approveCharge = computed(
  () => Number(gapSettings.value.approveChargeCredits) || 0
);

const suggestCharge = computed(
  () => Number(gapSettings.value.action_charges?.gap_suggest) || 0
);

const fixStatusLabel = status => {
  const key = `AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.STATUSES.${status}`;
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
  record.status === 'open' && record.analyzable && record.can_analyse;

const apiError = error =>
  error?.response?.data?.error ||
  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR');

const formatDate = value => (value ? new Date(value).toLocaleString() : '—');

const reasonLabel = reason => {
  const key = `AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.REASONS.${reason}`;
  return te(key) ? t(key) : reason || '—';
};

const outcomeLabel = outcome => {
  if (!outcome) return null;
  const key = `AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.OUTCOMES.${outcome}`;
  return te(key) ? t(key) : outcome;
};

const statusLabel = status => {
  const key = `AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.STATUSES.${status}`;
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

const questionLink = record => {
  if (!record.conversation_display_id) return null;
  const params = new URLSearchParams();
  if (record.source_message_id) {
    params.set('messageId', String(record.source_message_id));
  }
  const query = params.toString();
  return `/app/accounts/${currentAccountId.value}/conversations/${record.conversation_display_id}${query ? `?${query}` : ''}`;
};

const fetchRecords = async ({ silent = false } = {}) => {
  if (!silent) isLoading.value = true;
  try {
    const suggested = statusFilter.value === 'suggested';
    const { data } = await aiToolsAiUnansweredQueriesAPI.get({
      status: ['all', 'suggested'].includes(statusFilter.value)
        ? undefined
        : statusFilter.value,
      fix_status: suggested ? 'ready' : undefined,
      origin: originFilter.value === 'all' ? undefined : originFilter.value,
      sort: sortOrder.value === 'repeated' ? 'repeated' : undefined,
      q: searchQuery.value.trim() || undefined,
      page: page.value,
      per_page: perPage.value,
    });
    const payload = data.payload || [];
    meta.value = data.meta || {};
    if (!payload.length && page.value > 1) {
      // The last row of the page was removed, so step back to the previous page.
      page.value -= 1;
      await fetchRecords();
      return;
    }
    records.value = payload;
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR')
    );
  } finally {
    isLoading.value = false;
    schedulePoll();
  }
};

const updateStatus = async (record, status) => {
  updatingId.value = record.id;
  try {
    const { data } = await aiToolsAiUnansweredQueriesAPI.update(record.id, {
      ai_tools_ai_unanswered_query: { status },
    });
    applyRecord(data, matchesCurrentFilters);
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR')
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
    const removedId = recordToDelete.value.id;
    await aiToolsAiUnansweredQueriesAPI.delete(removedId);
    closeDeleteConfirmation();
    removeRecords([removedId]);
    if (!records.value.length && page.value > 1) page.value -= 1;
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.UPDATE_ERROR')
    );
  } finally {
    updatingId.value = null;
  }
};

const schedulePoll = () => {
  clearTimeout(pollTimer);
  if (!records.value.some(isFixBusy)) return;
  pollTimer = setTimeout(() => fetchRecords({ silent: true }), 5000);
};

const refresh = async () => {
  await fetchRecords();
};

const changeFilter = () => {
  page.value = 1;
  return refresh();
};

const changePerPage = size => {
  perPage.value = size;
  savePageSize(size);
  return changeFilter();
};

const toggleVisible = () => {
  selectAllMatching.value = false;
  if (allVisibleSelected.value) clear();
  else selectAll(records.value.map(record => record.id));
};
const clearSelection = () => {
  selectAllMatching.value = false;
  clear();
};
const selectAllFiltered = () => {
  selectAllMatching.value = true;
  clear();
};
const runBulk = async action => {
  if (
    action === 'delete' &&
    !window.confirm(
      t('AI_TOOLS_SETTINGS.BULK.CONFIRM_DELETE', {
        count: effectiveSelectedCount.value,
      })
    )
  )
    return;
  bulkBusy.value = true;
  try {
    const { data } = await aiToolsAiUnansweredQueriesAPI.bulk({
      bulk_action: action,
      ids: selectAllMatching.value ? [] : selectedIds.value,
      select_all: selectAllMatching.value,
      status:
        statusFilter.value === 'all'
          ? undefined
          : statusFilter.value === 'suggested'
            ? 'open'
            : statusFilter.value,
      fix_status: statusFilter.value === 'suggested' ? 'ready' : undefined,
      origin: originFilter.value === 'all' ? undefined : originFilter.value,
      q: searchQuery.value.trim() || undefined,
    });
    if (action === 'delete') removeRecords(data.ids || selectedIds.value);
    else if (data.ids) patchMany(data.ids, { status: data.status });
    clearSelection();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    bulkBusy.value = false;
  }
};

const analysisSeconds = computed(
  () => meta.value.daily_analysis?.seconds_until_available || 0
);
const analysisCountdown = useCountdown(analysisSeconds, () => fetchRecords());
const dailyAnalysisPercent = computed(() => {
  const limit = meta.value.daily_analysis?.limit || 0;
  const used = meta.value.daily_analysis?.used || 0;
  return limit ? Math.min(100, Math.round((used / limit) * 100)) : 0;
});

const loadSettings = async () => {
  try {
    const { data } = await aiToolsAiUnansweredQueriesAPI.getSettings();
    gapSettings.value = {
      ...(data.settings || {}),
      action_charges: data.action_charges || {},
    };
    feature.value = data.feature || feature.value;
  } catch (error) {
    useAlert(apiError(error));
  }
};

const liveRecord = computed(
  () =>
    records.value.find(record => record.id === reviewRecord.value?.id) ||
    reviewRecord.value
);

const isAnalysing = computed(
  () =>
    isStartingAnalyse.value ||
    (!!liveRecord.value && isFixBusy(liveRecord.value))
);

const analyse = async () => {
  isStartingAnalyse.value = true;
  try {
    await aiToolsAiUnansweredQueriesAPI.analyze(
      reviewRecord.value.id,
      dataUrl.value.trim()
    );
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isStartingAnalyse.value = false;
  }
};

// With an FAQ answer, the keyword rule is optional and stays closed so only one fix is offered.
const prefersFaq = analysis => Boolean(analysis?.faq_answer);

// Fills the open dialog with a finished AI suggestion without discarding what the admin already typed.
const applySuggestion = record => {
  const analysis = record.ai_analysis || {};
  const keepQuestion = reviewQuestion.value !== reviewRecord.value.question;
  isManualReview.value = false;
  reviewRecord.value = record;
  if (!keepQuestion) {
    reviewQuestion.value = analysis.faq_question || record.question;
  }
  if (!reviewAnswer.value.trim())
    reviewAnswer.value = analysis.faq_answer || '';
  if (!reviewUrl.value.trim()) reviewUrl.value = pagePart(analysis);
  spokeTest.value = null;
  loadTestState(record);
  if (analysis.spoke_draft) {
    spokeForm.value = {
      name: analysis.spoke_draft.name || '',
      description: analysis.spoke_draft.description || '',
      url: analysis.spoke_draft.url || '',
      ai_output_instruction: analysis.spoke_draft.ai_output_instruction || '',
    };
  }
  if (analysis.keyword_rule_draft && !prefersFaq(analysis)) {
    showRuleForm.value = true;
    fillRuleForm(analysis.keyword_rule_draft);
    loadIntentRules();
  }
};

watch(
  () => liveRecord.value?.fix_status,
  (status, previous) => {
    if (!reviewRecord.value || !isFixBusy({ fix_status: previous })) return;
    if (status === 'ready') applySuggestion(liveRecord.value);
    if (status === 'failed') {
      useAlert(liveRecord.value.ai_analysis?.error || apiError());
    }
  }
);

// A JSON API URL is spoke data, so it is never copied into the web page Source URL.
const pagePart = analysis =>
  analysis?.data_url_is_api ? '' : analysis?.data_url || '';

const openReview = record => {
  isManualReview.value = false;
  reviewRecord.value = record;
  reviewQuestion.value = record.ai_analysis?.faq_question || record.question;
  reviewAnswer.value = record.ai_analysis?.faq_answer || '';
  reviewUrl.value = pagePart(record.ai_analysis);
  dataUrl.value = '';
  spokeTest.value = null;
  loadTestState(record);
  const draft = record.ai_analysis?.spoke_draft;
  if (draft) {
    spokeForm.value = {
      name: draft.name || '',
      description: draft.description || '',
      url: draft.url || '',
      ai_output_instruction: draft.ai_output_instruction || '',
    };
  }
  if (
    record.ai_analysis?.keyword_rule_draft &&
    !prefersFaq(record.ai_analysis)
  ) {
    showRuleForm.value = true;
    fillRuleForm(record.ai_analysis.keyword_rule_draft);
    loadIntentRules();
  } else {
    showRuleForm.value = false;
  }
};

const openManualFix = record => {
  isManualReview.value = true;
  reviewRecord.value = record;
  reviewQuestion.value = record.question;
  reviewAnswer.value = '';
  reviewUrl.value = '';
  dataUrl.value = '';
  showRuleForm.value = false;
  loadTestState(record);
};

const openFix = record =>
  record.fix_status === 'ready' ? openReview(record) : openManualFix(record);

const showFix = record =>
  feature.value.gap_fix_enabled &&
  (record.fix_status === 'ready' || showManualFix(record) || isFixBusy(record));

const showManualFix = record =>
  record.status === 'open' &&
  !['queued', 'analyzing', 'approved'].includes(record.fix_status);

const approvedFixLines = record => {
  const analysis = record.ai_analysis || {};
  const lines = [];
  if (analysis.covered_by_rule) {
    lines.push(
      t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.COVERED_BY_RULE') +
        `: ${analysis.approved_rule || '—'}`
    );
  } else if (analysis.approved_rule) {
    const keywords = Array(
      analysis.approved_keywords || analysis.approved_keyword
    )
      .filter(Boolean)
      .join(', ');
    lines.push(
      `${t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVED_RULE')}: ${analysis.approved_rule}` +
        (keywords
          ? ` · ${t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVED_RULE_KEYWORDS')}: ${keywords}`
          : '')
    );
  }
  if (analysis.approved_spoke) {
    lines.push(
      `${t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVED_SPOKE')}: ${analysis.approved_spoke}`
    );
  }
  if (analysis.approved_question) {
    lines.push(
      `${t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVED_FAQ')}: ${analysis.approved_question}`
    );
  }
  if (analysis.approved_url) {
    lines.push(
      `${t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVED_URL')}: ${analysis.approved_url}`
    );
  }
  return lines;
};

const closeReview = () => {
  reviewRecord.value = null;
  showRuleForm.value = false;
  isManualReview.value = false;
};

const showRuleForm = ref(false);
const intentRules = ref([]);
const ruleId = ref('');
const ruleName = ref('');
const ruleKeywords = ref([]);
const newRuleKeyword = ref('');
const ruleDescription = ref('');
const ruleReply = ref('');
const isSavingRule = ref(false);
const ruleKeywordList = computed(() => ruleKeywords.value);
const keywordRuleNeedsReply = computed(() => {
  const analysis = liveRecord.value?.ai_analysis || {};
  if (analysis.verdict !== 'content_missing') return false;

  const selectedRule = intentRules.value.find(
    rule => String(rule.id) === ruleId.value
  );
  return !ruleReply.value.trim() && !selectedRule?.reply?.trim();
});
const keywordRuleDraft = computed(
  () => liveRecord.value?.ai_analysis?.keyword_rule_draft || null
);
const evidenceSources = computed(() => {
  const diagnostics = liveRecord.value?.ai_analysis?.diagnostics || {};
  return [...(diagnostics.vector || []), ...(diagnostics.keyword || [])]
    .map(row => row.source)
    .filter(Boolean)
    .filter((source, index, all) => all.indexOf(source) === index)
    .slice(0, 6);
});

const diagnosticsJson = computed(() =>
  JSON.stringify(liveRecord.value?.ai_analysis?.diagnostics || {}, null, 2)
);

const loadIntentRules = async () => {
  try {
    const { data } = await aiToolsAiIntentRulesAPI.get();
    intentRules.value = data;
  } catch (error) {
    intentRules.value = [];
  }
};

const normalizeRuleKeywords = values => {
  const list = Array.isArray(values)
    ? values
    : String(values || '').split(/[\n,]/);
  return list
    .map(keyword => keyword.trim().toLowerCase())
    .filter(Boolean)
    .filter((keyword, index, all) => all.indexOf(keyword) === index);
};

const fillRuleForm = draft => {
  const keywords = draft?.keywords?.length
    ? draft.keywords
    : [(reviewQuestion.value || '').trim().toLowerCase()].filter(Boolean);
  ruleId.value = draft?.target_rule_id ? String(draft.target_rule_id) : '';
  ruleName.value = draft?.name || '';
  ruleKeywords.value = normalizeRuleKeywords(keywords);
  newRuleKeyword.value = '';
  ruleDescription.value = draft?.description || '';
  ruleReply.value = draft?.reply || '';
};

const openRuleForm = async () => {
  showRuleForm.value = true;
  fillRuleForm(keywordRuleDraft.value);
  await loadIntentRules();
};

const addRuleKeyword = () => {
  ruleKeywords.value = normalizeRuleKeywords([
    ...ruleKeywords.value,
    ...normalizeRuleKeywords(newRuleKeyword.value),
  ]);
  newRuleKeyword.value = '';
};

const removeRuleKeyword = index => {
  ruleKeywords.value = ruleKeywords.value.filter((_, i) => i !== index);
};

const startManualFix = () => {
  isManualReview.value = true;
  reviewQuestion.value = reviewRecord.value?.question || reviewQuestion.value;
  reviewAnswer.value = '';
  reviewUrl.value = '';
  showRuleForm.value = false;
};

// Asks the admin to confirm when the knowledge base, spokes or keyword rules already cover this fix.
const confirmNoDuplicates = async params => {
  try {
    const { data } = await aiToolsAiUnansweredQueriesAPI.duplicates(
      reviewRecord.value.id,
      params
    );
    if (!data.duplicates?.length) return true;
    const lines = data.duplicates
      .map(item => `- ${item.name}: ${item.detail}`)
      .join('\n');
    // eslint-disable-next-line no-alert
    return window.confirm(
      `${t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DUPLICATE_CONFIRM')}\n\n${lines}`
    );
  } catch (error) {
    return true;
  }
};

const saveRule = async () => {
  const keywords = ruleKeywordList.value;
  if (
    !(await confirmNoDuplicates({
      kind: 'keyword',
      name: ruleId.value ? '' : ruleName.value.trim(),
      description: ruleId.value ? '' : ruleDescription.value.trim(),
      keywords: keywords.join('\n'),
    }))
  )
    return;
  isSavingRule.value = true;
  try {
    await aiToolsAiUnansweredQueriesAPI.addIntentKeyword(
      reviewRecord.value.id,
      {
        keywords,
        name: ruleId.value ? '' : ruleName.value.trim(),
        description: ruleId.value ? '' : ruleDescription.value.trim(),
        rule_id: ruleId.value,
        reply: ruleReply.value,
      }
    );
    useAlert(t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.SAVED'));
    closeReview();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSavingRule.value = false;
  }
};

const testDraft = async () => {
  isTestingDraft.value = true;
  draftTest.value = null;
  try {
    const { data } = await aiToolsAiUnansweredQueriesAPI.testDraft(
      reviewRecord.value.id,
      {
        question: reviewQuestion.value,
        answer: reviewAnswer.value,
        url: reviewUrl.value.trim() || dataUrl.value.trim(),
      }
    );
    draftTest.value = data;
    draftTests.value = data.tests;
    reviewRecord.value.test_counts = {
      ...reviewRecord.value.test_counts,
      draft: data.tests.used,
    };
    reviewRecord.value.ai_analysis = {
      ...reviewRecord.value.ai_analysis,
      draft_tests: data.tests.used,
    };
  } catch (error) {
    if (error.response?.data?.tests)
      draftTests.value = error.response.data.tests;
    useAlert(apiError(error));
  } finally {
    isTestingDraft.value = false;
  }
};

const testSpoke = async () => {
  isTestingSpoke.value = true;
  spokeTest.value = null;
  try {
    const { data } = await aiToolsAiUnansweredQueriesAPI.testSpoke(
      reviewRecord.value.id,
      spokeForm.value
    );
    spokeTest.value = data;
    spokeTests.value = data.tests || spokeTests.value;
    reviewRecord.value.ai_analysis = {
      ...reviewRecord.value.ai_analysis,
      spoke_tests: spokeTests.value.used,
    };
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isTestingSpoke.value = false;
  }
};

const approveSpoke = async () => {
  if (
    !(await confirmNoDuplicates({
      kind: 'spoke',
      name: spokeForm.value.name,
      url: spokeForm.value.url,
    }))
  )
    return;
  isReviewBusy.value = true;
  try {
    await aiToolsAiUnansweredQueriesAPI.approveSpoke(
      reviewRecord.value.id,
      spokeForm.value
    );
    useAlert(t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.CREATED_ALERT'));
    closeReview();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isReviewBusy.value = false;
  }
};

const approveFix = async () => {
  if (
    !(await confirmNoDuplicates({
      kind: 'faq',
      question: reviewQuestion.value,
      url: reviewUrl.value.trim(),
    }))
  )
    return;
  isReviewBusy.value = true;
  try {
    const save = isManualReview.value
      ? aiToolsAiUnansweredQueriesAPI.manualFix
      : aiToolsAiUnansweredQueriesAPI.approve;
    await save.call(aiToolsAiUnansweredQueriesAPI, reviewRecord.value.id, {
      question: reviewQuestion.value,
      answer: reviewAnswer.value,
      url: reviewUrl.value.trim(),
    });
    useAlert(t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVED_ALERT'));
    closeReview();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isReviewBusy.value = false;
  }
};

const revertFix = async record => {
  // eslint-disable-next-line no-alert
  if (!window.confirm(t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.REVERT_CONFIRM')))
    return;
  updatingId.value = record.id;
  try {
    await aiToolsAiUnansweredQueriesAPI.revert(record.id);
    useAlert(t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.REVERTED_ALERT'));
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    updatingId.value = null;
  }
};

const rejectFix = async () => {
  isReviewBusy.value = true;
  try {
    await aiToolsAiUnansweredQueriesAPI.reject(reviewRecord.value.id);
    closeReview();
    await fetchRecords({ silent: true });
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isReviewBusy.value = false;
  }
};

const verdictLabel = verdict => {
  const key = `AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.VERDICTS.${verdict}`;
  return te(key) ? t(key) : verdict || '—';
};

onMounted(async () => {
  await Promise.all([refresh(), loadSettings()]);
});
let hasActivatedOnce = false;
// The settings wrapper keeps pages alive, so reloading on re-entry avoids a stale list.
onActivated(() => {
  if (!hasActivatedOnce) {
    hasActivatedOnce = true;
    return;
  }
  fetchRecords({ silent: true });
});
onBeforeUnmount(() => clearTimeout(pollTimer));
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
        :title="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.TITLE')"
        :description="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.DESCRIPTION')"
        :link-text="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.LEARN_MORE')"
        feature-name="ai_knowledge_gaps"
        :search-placeholder="
          t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.SEARCH_PLACEHOLDER')
        "
      >
        <template #after-description>
          <AiUsagePanel
            feature="gap"
            :show-when-empty="feature.gap_fix_enabled"
            :show-table="false"
          >
            <template #default="{ usage }">
              <div v-if="feature.gap_fix_enabled">
                <p class="mb-1 text-sm font-medium text-n-slate-12">
                  {{ t('AI_TOOLS_SETTINGS.LIMITS.USAGE_TITLE') }}
                </p>
                <div class="flex flex-col gap-3 text-xs text-n-slate-11">
                  <div v-if="meta.daily_analysis?.limit > 0">
                    <div class="flex items-center justify-between text-xs">
                      <span>
                        {{
                          t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DAILY_LABEL')
                        }}
                      </span>
                      <span
                        :class="
                          meta.daily_analysis.reached ? 'text-n-amber-11' : ''
                        "
                      >
                        {{
                          t(
                            'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DAILY_COUNTER',
                            {
                              used: meta.daily_analysis.used || 0,
                              limit: meta.daily_analysis.limit,
                            }
                          )
                        }}
                      </span>
                    </div>
                    <div
                      class="w-full h-2 mt-1 rounded bg-n-alpha-2"
                      role="progressbar"
                      :aria-valuenow="meta.daily_analysis.used || 0"
                      :aria-valuemax="meta.daily_analysis.limit"
                      :aria-label="
                        t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DAILY_LABEL')
                      "
                    >
                      <div
                        class="h-2 rounded transition-all duration-500"
                        :class="
                          meta.daily_analysis.reached
                            ? 'bg-n-ruby-9'
                            : 'bg-n-brand'
                        "
                        :style="{ width: `${dailyAnalysisPercent}%` }"
                      />
                    </div>
                    <p class="mt-1 mb-0 text-xs">
                      {{
                        t(
                          'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DAILY_RESET_HINT'
                        )
                      }}
                      <template
                        v-if="
                          meta.daily_analysis.reached &&
                          analysisCountdown.active.value
                        "
                      >
                        {{
                          t(
                            'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.NEXT_ANALYSIS_IN',
                            {
                              time: analysisCountdown.text.value,
                            }
                          )
                        }}
                      </template>
                    </p>
                  </div>
                </div>
                <div
                  v-if="approveCharge > 0 || suggestCharge > 0"
                  class="grid grid-cols-1 gap-x-6 gap-y-1 pt-3 mt-3 text-xs border-t sm:grid-cols-2 border-n-slate-3 text-n-slate-11"
                >
                  <div
                    v-if="approveCharge > 0"
                    class="flex items-center justify-between gap-2"
                  >
                    <span>
                      {{
                        t(
                          'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVAL_CREDITS'
                        )
                      }}
                    </span>
                    <span class="font-medium whitespace-nowrap text-n-slate-12">
                      {{
                        t(
                          'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVAL_VALUE',
                          {
                            month: meta.fix_credits_month || 0,
                            total: meta.fix_credits_total || 0,
                          }
                        )
                      }}
                    </span>
                  </div>
                  <div
                    v-if="
                      suggestCharge > 0 &&
                      usage?.features?.gap_analysis?.credits !== null &&
                      usage?.features?.gap_analysis?.credits !== undefined
                    "
                    class="flex items-center justify-between gap-2"
                  >
                    <span>
                      {{
                        t(
                          'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SUGGEST_CREDITS'
                        )
                      }}
                    </span>
                    <span class="font-medium whitespace-nowrap text-n-slate-12">
                      {{
                        Number(
                          usage.features.gap_analysis.credits
                        ).toLocaleString()
                      }}
                    </span>
                  </div>
                </div>
              </div>
            </template>
          </AiUsagePanel>
        </template>
        <template #count>
          <span class="text-body-main text-n-slate-11">
            {{
              t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.OPEN_COUNT', {
                count: meta.open_count || 0,
              })
            }}
          </span>
        </template>
        <template #actions>
          <label class="flex items-center gap-2 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.STATUS_FILTER') }}
            <select
              v-model="statusFilter"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              @change="changeFilter()"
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
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ORIGIN_FILTER') }}
            <select
              v-model="originFilter"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              @change="changeFilter()"
            >
              <option value="all">
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.ALL') }}
              </option>
              <option value="conversation">
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.CONVERSATION') }}
              </option>
              <option value="playground">
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.PLAYGROUND') }}
              </option>
            </select>
          </label>
          <label class="flex items-center gap-2 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.SORT') }}
            <select
              v-model="sortOrder"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              @change="changeFilter()"
            >
              <option value="latest">
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.SORTS.LATEST') }}
              </option>
              <option value="repeated">
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.SORTS.REPEATED') }}
              </option>
            </select>
          </label>
        </template>
      </BaseSettingsHeader>
    </template>

    <template #body>
      <BulkActionBar
        :count="effectiveSelectedCount"
        :actions="bulkActions"
        :busy="bulkBusy"
        @action="runBulk"
        @clear="clearSelection"
      />
      <button
        v-if="
          selectedCount && !selectAllMatching && meta.count > records.length
        "
        type="button"
        class="mb-3 text-xs text-n-brand"
        @click="selectAllFiltered"
      >
        {{ t('AI_TOOLS_SETTINGS.BULK.SELECT_ALL', { count: meta.count }) }}
      </button>
      <p
        v-if="!feature.gap_fix_enabled"
        class="p-3 mb-4 text-xs rounded-lg outline outline-1 outline-n-weak text-n-slate-11"
      >
        {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.DISABLED_NOTICE') }}
      </p>
      <p
        v-if="feature.gap_fix_enabled && meta.daily_analysis?.reached"
        class="p-3 mb-4 text-xs rounded-lg bg-n-amber-2 outline outline-1 outline-n-amber-6 text-n-amber-11"
        role="alert"
      >
        {{
          t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DAILY_LIMIT_REACHED', {
            used: meta.daily_analysis.used,
            limit: meta.daily_analysis.limit,
          })
        }}
      </p>
      <BaseTable
        :headers="headers"
        :items="filteredRecords"
        :no-data-message="t('AI_TOOLS_SETTINGS.NO_RESULTS')"
      >
        <template #header-0>
          <input
            type="checkbox"
            :checked="allVisibleSelected"
            :aria-label="t('AI_TOOLS_SETTINGS.BULK.CLEAR')"
            @change="toggleVisible"
          />
        </template>
        <template #row="{ items }">
          <BaseTableRow v-for="record in items" :key="record.id" :item="record">
            <BaseTableCell class="align-top">
              <input
                type="checkbox"
                :checked="isSelected(record.id)"
                @change="toggle(record.id)"
              />
            </BaseTableCell>
            <BaseTableCell class="align-top whitespace-nowrap">
              <span class="text-xs text-n-slate-11">{{
                formatDate(record.created_at)
              }}</span>
            </BaseTableCell>
            <BaseTableCell class="align-top">
              <a
                v-if="questionLink(record)"
                :href="questionLink(record)"
                target="_blank"
                rel="noopener noreferrer"
                class="block mb-1 text-sm text-n-blue-11 underline [overflow-wrap:anywhere] hover:text-n-blue-12"
              >
                {{ record.question }}
              </a>
              <p
                v-else
                class="mb-1 text-sm text-n-slate-12 [overflow-wrap:anywhere]"
              >
                {{ record.question }}
              </p>
              <span
                v-if="record.origin === 'playground'"
                class="inline-block px-2 py-0.5 mb-1 text-xs rounded-full bg-n-iris-3 text-n-iris-11"
              >
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ORIGINS.PLAYGROUND') }}
              </span>
              <div
                v-if="record.similar_gaps?.length"
                class="mt-2 text-xs text-n-slate-11"
              >
                <span class="font-medium">
                  {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.SIMILAR_QUESTIONS') }}
                </span>
                <ul class="pl-4 mt-1 list-disc">
                  <li v-for="gap in record.similar_gaps" :key="gap.id">
                    {{ gap.question }} ({{ Math.round(gap.similarity * 100) }}%)
                  </li>
                </ul>
              </div>
              <p
                v-if="record.intent || record.route"
                class="mb-0 text-xs text-n-slate-11"
              >
                {{ intentRouteLabel(record) }}
              </p>
              <p
                v-if="record.intent && record.route === 'rag'"
                class="mt-1 mb-0 text-xs text-n-slate-10"
              >
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.KEYWORD_RAG_NOTE') }}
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
                v-if="
                  (record.rag_source_labels?.length ??
                    record.rag_sources?.length)
                "
                class="flex flex-col gap-1"
              >
                <span
                  v-for="source in record.rag_source_labels?.length
                    ? record.rag_source_labels
                    : record.rag_sources"
                  :key="source"
                  class="text-xs text-n-slate-11 [overflow-wrap:anywhere]"
                >
                  {{ source }}
                </span>
              </div>
              <span v-else class="text-xs text-n-slate-11">
                {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.NO_SOURCES') }}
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
                <template v-if="record.fix_credits_charged">
                  ·
                  {{
                    t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.ROW_CREDITS', {
                      count: record.fix_credits_charged,
                    })
                  }}
                </template>
              </span>
              <p
                v-if="
                  record.fix_status === 'failed' && record.ai_analysis?.error
                "
                class="mt-1 mb-0 text-xs text-n-ruby-11 [overflow-wrap:anywhere]"
              >
                {{ record.ai_analysis.error }}
              </p>
              <div
                v-if="record.fix_status === 'approved'"
                class="mt-1 text-xs text-n-teal-11 [overflow-wrap:anywhere]"
              >
                <div v-for="line in approvedFixLines(record)" :key="line">
                  {{ line }}
                </div>
              </div>
              <p
                v-if="
                  record.fix_status === 'approved' &&
                  record.ai_analysis?.verification &&
                  record.ai_analysis.verification.passed === false
                "
                class="mt-1 mb-0 text-xs text-n-amber-11 [overflow-wrap:anywhere]"
              >
                {{
                  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.VERIFICATION_FAILED')
                }}
                <span v-if="record.ai_analysis.verification.error">
                  {{ record.ai_analysis.verification.error }}
                </span>
              </p>
              <p
                v-if="record.ai_analysis?.auto_fix_stopped"
                class="mt-1 mb-0 text-xs text-n-amber-11 [overflow-wrap:anywhere]"
              >
                {{ record.ai_analysis.auto_fix_note }}
              </p>
            </BaseTableCell>

            <BaseTableCell align="end" class="align-top">
              <div class="flex justify-end gap-2">
                <Button
                  v-if="showFix(record)"
                  v-tooltip.top="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.FIX')"
                  :icon="
                    record.fix_status === 'ready'
                      ? 'i-lucide-clipboard-check'
                      : 'i-lucide-pencil-line'
                  "
                  :blue="record.fix_status === 'ready'"
                  :slate="record.fix_status !== 'ready'"
                  sm
                  :is-loading="updatingId === record.id || isFixBusy(record)"
                  @click="openFix(record)"
                />
                <Button
                  v-if="record.fix_status === 'approved'"
                  v-tooltip.top="
                    t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.REVERT')
                  "
                  icon="i-lucide-undo-2"
                  slate
                  sm
                  :is-loading="updatingId === record.id"
                  @click="revertFix(record)"
                />
                <Button
                  v-if="record.status === 'open'"
                  v-tooltip.top="
                    t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.RESOLVE')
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
                    t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.IGNORE')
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
                    t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.REOPEN')
                  "
                  icon="i-lucide-rotate-ccw"
                  slate
                  sm
                  :is-loading="updatingId === record.id"
                  @click="updateStatus(record, 'open')"
                />
                <Button
                  v-tooltip.top="
                    t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.ACTIONS.DELETE')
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
      <ListPaginationFooter
        :page="page"
        :per-page="perPage"
        :total-items="meta.count || 0"
        @update:page="changePage"
        @update:per-page="changePerPage"
      />
    </template>
  </SettingsLayout>

  <woot-modal
    :show="!!reviewRecord"
    full-width
    contained
    :on-close="closeReview"
  >
    <div
      v-if="reviewRecord"
      class="flex flex-col self-start w-full gap-5 p-6 max-h-[90vh] overflow-y-auto"
    >
      <header class="flex items-start justify-between gap-4">
        <div>
          <h3 class="mb-0 text-lg font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.FIX_TITLE') }}
          </h3>
          <p class="mt-1 mb-0 text-sm text-n-slate-11">
            {{ reviewRecord.question }}
          </p>
        </div>
        <span
          v-if="liveRecord?.fix_status"
          class="inline-flex px-2 py-0.5 text-xs font-medium rounded-md whitespace-nowrap"
          :class="fixStatusClass(liveRecord.fix_status)"
        >
          {{ fixStatusLabel(liveRecord.fix_status) }}
        </span>
      </header>

      <section
        v-if="showAnalyse(reviewRecord) && feature.gap_fix_enabled"
        class="flex flex-col gap-3 p-4 rounded-xl outline outline-1 outline-n-weak bg-n-alpha-black2"
      >
        <div class="flex flex-wrap items-center justify-between gap-3">
          <div>
            <p class="mb-0 text-sm font-medium text-n-slate-12">
              {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.AI_TITLE') }}
            </p>
            <p class="mt-1 mb-0 text-xs text-n-slate-11">
              {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.AI_SUBTITLE') }}
            </p>
          </div>
          <Button
            icon="i-lucide-sparkles"
            :label="
              suggestCharge > 0
                ? t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.ANALYSE_CHARGED', {
                    count: suggestCharge,
                  })
                : t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.ANALYSE')
            "
            :is-loading="isAnalysing"
            :disabled="isAnalysing"
            @click="analyse"
          />
        </div>
        <p v-if="isAnalysing" class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.AI_PROGRESS') }}
        </p>
        <details class="text-xs text-n-slate-11">
          <summary class="cursor-pointer">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DATA_URL_TOGGLE') }}
          </summary>
          <label class="mt-2 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.DATA_URL') }}
            <input
              v-model="dataUrl"
              type="url"
              placeholder="https://example.com/data.json"
            />
          </label>
          <p class="mt-1 mb-0 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.DATA_URL_HELP') }}
          </p>
        </details>
      </section>

      <section
        v-if="
          !isManualReview &&
          liveRecord?.ai_analysis &&
          !liveRecord.ai_analysis.error
        "
        class="flex flex-col gap-1 p-4 rounded-xl outline outline-1 outline-n-weak"
      >
        <div class="flex flex-wrap items-center gap-2">
          <span class="text-xs font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.AI_CARD_TITLE') }}
          </span>
          <span class="text-xs text-n-slate-11">
            {{ verdictLabel(liveRecord.ai_analysis.verdict) }}
          </span>
        </div>
        <p
          v-if="liveRecord.ai_analysis.summary"
          class="mb-0 text-sm text-n-slate-12"
        >
          {{ liveRecord.ai_analysis.summary }}
        </p>
        <p
          v-if="liveRecord.ai_analysis.admin_notes"
          class="mb-0 text-xs text-n-slate-11"
        >
          <span class="font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.WHAT_TO_DO') }}
          </span>
          {{ liveRecord.ai_analysis.admin_notes }}
        </p>
        <p
          v-if="liveRecord.ai_analysis.disabled_spokes?.length"
          class="mb-0 text-xs font-medium text-n-ruby-11"
        >
          {{
            t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE_DISABLED', {
              names: liveRecord.ai_analysis.disabled_spokes.join(', '),
            })
          }}
        </p>
      </section>
      <p
        v-if="liveRecord?.ai_analysis?.error"
        class="mb-0 text-xs text-n-ruby-11"
      >
        {{ liveRecord.ai_analysis.error }}
      </p>
      <p
        v-if="
          !isManualReview &&
          !isSpokeReview &&
          liveRecord?.fix_status === 'ready' &&
          !reviewAnswer.trim() &&
          !reviewUrl.trim() &&
          !keywordRuleDraft
        "
        class="mb-0 text-xs text-n-amber-11"
      >
        {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.NO_SUGGESTION') }}
      </p>

      <section
        v-if="isSpokeReview"
        class="flex flex-col gap-3 p-4 rounded-xl outline outline-1 outline-n-weak"
      >
        <div>
          <h4 class="mb-0 text-sm font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE_CARD_TITLE') }}
          </h4>
          <p class="mt-1 mb-0 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.INTRO') }}
          </p>
        </div>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.NAME') }}
          <input v-model="spokeForm.name" type="text" />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.DESCRIPTION') }}
          <textarea v-model="spokeForm.description" rows="3" />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.URL') }}
          <input v-model="spokeForm.url" type="text" />
        </label>
        <p
          v-if="reviewRecord.ai_analysis.spoke_draft.payload_warning"
          class="mb-0 text-xs text-n-amber-11"
        >
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.SIZE_WARNING') }}
        </p>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.OUTPUT') }}
          <textarea v-model="spokeForm.ai_output_instruction" rows="5" />
        </label>
        <div class="flex flex-wrap items-center gap-2">
          <Button
            faded
            slate
            sm
            :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.TEST')"
            :is-loading="isTestingSpoke"
            :disabled="limitReached(spokeTests)"
            @click="testSpoke"
          />
          <span
            v-if="spokeTests.limit > 0"
            class="text-xs"
            :class="
              limitReached(spokeTests) ? 'text-n-amber-11' : 'text-n-slate-11'
            "
          >
            {{
              limitReached(spokeTests)
                ? t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.TEST_LIMIT_REACHED', {
                    limit: spokeTests.limit,
                  })
                : t(
                    'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.TEST_COUNTER',
                    spokeTests
                  )
            }}
          </span>
          <span class="text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.TEST_NOTICE') }}
          </span>
        </div>
        <pre
          v-if="spokeTest"
          class="p-3 mb-0 text-xs whitespace-pre-wrap rounded-lg bg-n-alpha-black2 text-n-slate-12"
          >{{ spokeTest.reply }}</pre
        >
        <div class="flex justify-end">
          <Button
            :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SPOKE.APPROVE')"
            :is-loading="isReviewBusy"
            :disabled="!spokeForm.name.trim() || !spokeForm.url.trim()"
            @click="approveSpoke"
          />
        </div>
      </section>

      <section
        v-if="
          !isSpokeReview &&
          (isManualReview ||
            reviewAnswer.trim() ||
            reviewUrl.trim() ||
            !keywordRuleDraft)
        "
        class="flex flex-col gap-3 p-4 rounded-xl outline outline-1 outline-n-weak"
      >
        <div>
          <h4 class="mb-0 text-sm font-medium text-n-slate-12">
            {{
              isManualReview
                ? t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.MANUAL_CARD_TITLE')
                : t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.ANSWER_CARD_TITLE')
            }}
          </h4>
          <p class="mt-1 mb-0 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.ANSWER_CARD_HINT') }}
          </p>
          <p
            v-if="!isManualReview && keywordRuleDraft && reviewAnswer.trim()"
            class="mt-1 mb-0 text-xs font-medium text-n-slate-12"
          >
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.FAQ_RECOMMENDED') }}
          </p>
        </div>
        <div
          v-if="!isManualReview && evidenceSources.length"
          class="flex flex-wrap items-center gap-1 text-xs text-n-slate-11"
        >
          <span class="font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.SOURCES_FOUND') }}
          </span>
          <span
            v-for="source in evidenceSources"
            :key="source"
            class="px-2 py-0.5 rounded-md bg-n-alpha-black2 [overflow-wrap:anywhere]"
          >
            {{ source }}
          </span>
        </div>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.FAQ_QUESTION') }}
          <input v-model="reviewQuestion" type="text" />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.FAQ_ANSWER') }}
          <textarea v-model="reviewAnswer" rows="6" />
        </label>
        <details class="text-xs text-n-slate-11">
          <summary class="cursor-pointer">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.URL_LABEL') }}
          </summary>
          <label class="mt-2 text-xs text-n-slate-11">
            <input
              v-model="reviewUrl"
              type="url"
              :placeholder="
                t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.URL_PLACEHOLDER')
              "
            />
          </label>
          <p class="mt-1 mb-0 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.URL_NOTICE') }}
          </p>
        </details>
        <div class="flex flex-wrap items-center gap-2">
          <Button
            faded
            slate
            sm
            :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.TEST_DRAFT')"
            :is-loading="isTestingDraft"
            :disabled="
              !reviewQuestion.trim() ||
              (!reviewAnswer.trim() && !reviewUrl.trim() && !dataUrl.trim()) ||
              limitReached(draftTests)
            "
            @click="testDraft"
          />
          <span
            v-if="draftTests.limit > 0"
            class="text-xs"
            :class="
              limitReached(draftTests) ? 'text-n-amber-11' : 'text-n-slate-11'
            "
          >
            {{
              limitReached(draftTests)
                ? t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.TEST_LIMIT_REACHED', {
                    limit: draftTests.limit,
                  })
                : t(
                    'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.TEST_COUNTER',
                    draftTests
                  )
            }}
          </span>
          <span class="text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.TEST_DRAFT_HINT') }}
          </span>
        </div>
        <div v-if="draftTest" class="flex flex-col gap-1">
          <p v-if="!draftTest.uses_draft" class="mb-0 text-xs text-n-amber-11">
            {{
              t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DRAFT_NOT_USED', {
                route: draftTest.intent || draftTest.route,
              })
            }}
          </p>
          <pre
            class="p-3 mb-0 text-xs whitespace-pre-wrap rounded-lg bg-n-alpha-black2 text-n-slate-12"
            >{{ draftTest.reply }}</pre
          >
        </div>
        <p
          v-if="!isManualReview && !reviewAnswer.trim() && !reviewUrl.trim()"
          class="mb-0 text-xs text-n-amber-11"
        >
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.NO_DRAFT') }}
        </p>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.FREE_NOTICE') }}
        </p>
        <div class="flex justify-end">
          <Button
            :label="
              isManualReview
                ? t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.MANUAL_SAVE')
                : t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.APPROVE')
            "
            :is-loading="isReviewBusy"
            :disabled="
              isAnalysing || (!reviewAnswer.trim() && !reviewUrl.trim())
            "
            @click="approveFix"
          />
        </div>
      </section>

      <section
        v-if="showRuleForm"
        class="flex flex-col gap-3 p-4 rounded-xl outline outline-1 outline-n-weak"
      >
        <div class="flex items-start justify-between gap-3">
          <div>
            <h4 class="mb-0 text-sm font-medium text-n-slate-12">
              {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.KEYWORD_CARD_TITLE') }}
            </h4>
            <p class="mt-1 mb-0 text-xs text-n-slate-11">
              {{
                keywordRuleDraft
                  ? t(
                      'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.KEYWORD_CARD_SUGGESTED'
                    )
                  : t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.KEYWORD_CARD_HINT')
              }}
            </p>
          </div>
          <Button
            faded
            slate
            sm
            :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.CANCEL')"
            @click="showRuleForm = false"
          />
        </div>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.TARGET') }}
          <select v-model="ruleId">
            <option value="">
              {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.NEW') }}
            </option>
            <option
              v-for="rule in intentRules"
              :key="rule.id"
              :value="String(rule.id)"
            >
              {{ rule.name }}
            </option>
          </select>
        </label>
        <label v-if="!ruleId" class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.NAME') }}
          <input
            v-model="ruleName"
            type="text"
            :placeholder="
              t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.NAME_HINT')
            "
          />
        </label>
        <div class="flex flex-col gap-1">
          <span class="text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.KEYWORDS') }}
          </span>
          <div
            class="flex flex-wrap items-center gap-2 p-2 rounded-lg outline outline-1 outline-n-weak"
          >
            <span
              v-for="(keyword, index) in ruleKeywords"
              :key="keyword"
              class="inline-flex items-center gap-1 px-2 py-1 text-xs rounded-md bg-n-alpha-black2 text-n-slate-12"
            >
              {{ keyword }}
              <button
                type="button"
                class="text-n-slate-11 hover:text-n-ruby-11"
                :aria-label="
                  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.REMOVE_KEYWORD')
                "
                @click="removeRuleKeyword(index)"
              >
                {{
                  t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.REMOVE_SYMBOL')
                }}
              </button>
            </span>
            <input
              v-model="newRuleKeyword"
              type="text"
              class="flex-1 min-w-[12rem] !mb-0 !border-0 !p-0 !shadow-none !bg-transparent"
              :placeholder="
                t(
                  'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.KEYWORD_PLACEHOLDER'
                )
              "
              @keydown.enter.prevent="addRuleKeyword"
            />
            <Button
              faded
              slate
              sm
              :label="
                t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.ADD_KEYWORD')
              "
              @click="addRuleKeyword"
            />
          </div>
          <span v-if="!ruleKeywords.length" class="text-xs text-n-amber-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.KEYWORD_EMPTY') }}
          </span>
        </div>
        <label v-if="!ruleId" class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.DESCRIPTION') }}
          <textarea
            v-model="ruleDescription"
            rows="2"
            :placeholder="
              t(
                'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.DESCRIPTION_PLACEHOLDER'
              )
            "
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{
            liveRecord?.ai_analysis?.verdict === 'content_missing'
              ? t(
                  'AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.REPLY_REQUIRED_LABEL'
                )
              : t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.REPLY_OPTIONAL')
          }}
          <textarea
            v-model="ruleReply"
            rows="3"
            :placeholder="
              t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.REPLY_HINT')
            "
          />
        </label>
        <p v-if="keywordRuleNeedsReply" class="mb-0 text-xs text-n-amber-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.REPLY_REQUIRED') }}
        </p>
        <p class="mb-0 text-xs text-n-amber-11">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.WARNING') }}
        </p>
        <div class="flex justify-end gap-2">
          <Button
            faded
            slate
            :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.CANCEL')"
            @click="showRuleForm = false"
          />
          <Button
            :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.SAVE')"
            :is-loading="isSavingRule"
            :disabled="!ruleKeywords.length || keywordRuleNeedsReply"
            @click="saveRule"
          />
        </div>
      </section>

      <section
        v-if="!isSpokeReview"
        class="flex flex-col gap-2 p-4 rounded-xl border border-dashed border-n-weak"
      >
        <div class="flex flex-wrap items-center justify-between gap-2">
          <span class="text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.MORE_WAYS') }}
          </span>
          <div class="flex flex-wrap gap-2">
            <Button
              v-if="!showRuleForm"
              faded
              slate
              sm
              icon="i-lucide-tags"
              :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.OPEN')"
              @click="openRuleForm()"
            />
            <Button
              v-if="!isManualReview"
              faded
              slate
              sm
              icon="i-lucide-pencil-line"
              :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.WRITE_MANUAL')"
              @click="startManualFix"
            />
          </div>
        </div>
        <router-link
          :to="{ name: 'ai_tools_spoke_configs' }"
          class="text-xs text-n-brand"
        >
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.RULE.SPOKE_LINK') }}
        </router-link>
      </section>

      <details
        v-if="
          isSuperAdmin &&
          !isManualReview &&
          liveRecord?.ai_analysis?.diagnostics
        "
        class="text-xs text-n-slate-11"
      >
        <summary class="cursor-pointer">
          {{ t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.ADVANCED_DETAILS') }}
        </summary>
        <pre
          class="p-3 mt-2 mb-0 overflow-x-auto text-xs whitespace-pre-wrap rounded-lg bg-n-alpha-black2 text-n-slate-12"
          >{{ diagnosticsJson }}</pre
        >
      </details>

      <footer class="flex justify-end gap-2 pt-1">
        <Button
          faded
          slate
          :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.CANCEL')"
          :disabled="isReviewBusy"
          @click="closeReview"
        />
        <Button
          v-if="
            !isManualReview &&
            liveRecord?.fix_status === 'ready' &&
            !reviewRecord.fix_auto
          "
          faded
          slate
          :label="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.REJECT')"
          :disabled="isReviewBusy"
          @click="rejectFix"
        />
      </footer>
    </div>
  </woot-modal>

  <woot-delete-modal
    v-model:show="showDeleteConfirmation"
    :on-close="closeDeleteConfirmation"
    :on-confirm="deleteRecord"
    :title="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.TITLE')"
    :message="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.MESSAGE')"
    :message-value="recordToDelete?.question || ''"
    :confirm-text="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.YES')"
    :reject-text="t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.DELETE_CONFIRM.NO')"
  />
</template>
