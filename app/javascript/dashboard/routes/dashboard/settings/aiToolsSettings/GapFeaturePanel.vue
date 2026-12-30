<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useCountdown } from 'dashboard/composables/useCountdown';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { aiToolsGapFeatureAPI } from 'dashboard/api/aiToolsSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import AiUsageSummary from './AiUsageSummary.vue';
import { formatProviderCost } from './providerCost';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();

const fixEnabled = ref(true);
const autoFixEnabled = ref(true);
const approveCharge = ref(0);
const fix = ref({
  maxAnalysesPerDay: 0,
  maxAnalysesPerQuestion: 0,
  maxFaqTests: 3,
  maxSpokeTests: 5,
  draftTestSkipIntent: false,
  fullVerify: false,
  deepResearch: false,
});
const spend = ref(null);
const usage = ref(null);
const daily = ref({});
const isLoading = ref(false);
const isSaving = ref(false);

const dailySeconds = computed(() => daily.value.seconds_until_available || 0);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  if (data.analysis_cost_usd !== undefined) spend.value = data;
  if (data.usage) usage.value = data.usage;
  fixEnabled.value = data.gap_fix_enabled !== false;
  autoFixEnabled.value = data.gap_auto_fix_enabled !== false;
  approveCharge.value = data.approve_charge_credits ?? 0;
  fix.value = { ...fix.value, ...(data.settings || {}) };
  daily.value = data.daily_analysis || {};
};

const applyUsage = data => {
  if (data.analysis_cost_usd !== undefined) spend.value = data;
  if (data.usage) usage.value = data.usage;
  daily.value = data.daily_analysis || {};
};

const load = async ({ usageOnly = false } = {}) => {
  if (!usageOnly) isLoading.value = true;
  try {
    const { data } = await aiToolsGapFeatureAPI.getSettings();
    if (usageOnly) applyUsage(data);
    else apply(data);
  } catch (error) {
    if (!usageOnly) useAlert(apiError(error));
  } finally {
    if (!usageOnly) isLoading.value = false;
  }
};

const dailyCountdown = useCountdown(dailySeconds, () =>
  load({ usageOnly: true })
);

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await aiToolsGapFeatureAPI.updateSettings({
      gap_fix_enabled: fixEnabled.value,
      gap_auto_fix_enabled: autoFixEnabled.value,
      approve_charge_credits:
        approveCharge.value === '' ? 0 : approveCharge.value,
      // The analysis model is edited in the AI model providers panel.
      settings: fix.value,
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.GAP_FEATURE.SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

const refreshUsage = () => load({ usageOnly: true });
const { startRefetching } = useLiveRefresh(refreshUsage, 15000);
useEmitter(AI_USAGE_CHANGED, refreshUsage);

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <div
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    :class="{ 'opacity-60': isLoading }"
  >
    <h3 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.DESCRIPTION') }}
    </p>
    <section class="flex flex-wrap items-end gap-x-6 gap-y-3">
      <div class="flex items-center gap-2 text-sm text-n-slate-12">
        <Switch v-model="fixEnabled" />
        <span>{{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.FIX_ENABLED') }}</span>
      </div>
      <div class="flex items-center gap-2 text-sm text-n-slate-12">
        <Switch v-model="autoFixEnabled" :disabled="!fixEnabled" />
        <span>{{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.AUTO_FIX_ENABLED') }}</span>
      </div>
    </section>
    <p v-if="spend" class="mt-3 mb-0 text-xs text-n-slate-11">
      {{
        t('AI_TOOLS_SETTINGS.GAP_FEATURE.SPEND', {
          cost: formatProviderCost(spend.analysis_cost_usd, spend.currency),
          count: spend.analyses_count,
          credits: spend.credits_charged,
        })
      }}
    </p>
    <AiUsageSummary :usage="usage" feature="gap" />
    <section class="pt-3 mt-4 border-t border-n-slate-3">
      <h4 class="mb-2 text-xs font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.SECTION_ANALYSIS') }}
      </h4>
      <div class="flex flex-wrap items-end gap-3">
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.APPROVE_CHARGE') }}
          <input
            v-model.number="approveCharge"
            type="number"
            min="0"
            max="1000"
            step="1"
            class="!mb-0 w-32"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.MAX_PER_DAY') }}
          <input
            v-model.number="fix.maxAnalysesPerDay"
            type="number"
            min="0"
            class="!mb-0 w-32"
          />
          <span
            v-if="daily.limit > 0"
            class="block mt-1"
            :class="daily.reached ? 'text-n-amber-11' : ''"
          >
            {{
              t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DAILY_USAGE', {
                used: daily.used || 0,
                limit: daily.limit,
              })
            }}
            <template v-if="daily.reached && dailyCountdown.active.value">
              {{
                t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.NEXT_ANALYSIS_IN', {
                  time: dailyCountdown.text.value,
                })
              }}
            </template>
          </span>
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.MAX_ANALYSES') }}
          <input
            v-model.number="fix.maxAnalysesPerQuestion"
            type="number"
            min="0"
            max="100"
            class="!mb-0 w-32"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.MAX_FAQ_TESTS') }}
          <input
            v-model.number="fix.maxFaqTests"
            type="number"
            min="0"
            max="100"
            class="!mb-0 w-32"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.MAX_SPOKE_TESTS') }}
          <input
            v-model.number="fix.maxSpokeTests"
            type="number"
            min="0"
            max="100"
            class="!mb-0 w-32"
          />
        </label>
        <div class="flex items-center gap-2 pb-2 text-xs text-n-slate-11">
          <Switch v-model="fix.draftTestSkipIntent" />
          <span>{{
            t('AI_TOOLS_SETTINGS.GAP_FEATURE.DRAFT_SKIP_INTENT')
          }}</span>
        </div>
        <div class="flex items-center gap-2 pb-2 text-xs text-n-slate-11">
          <Switch v-model="fix.fullVerify" />
          <span>{{
            t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.FULL_VERIFY')
          }}</span>
        </div>
        <div class="flex items-center gap-2 pb-2 text-xs text-n-slate-11">
          <Switch v-model="fix.llmKeywordRuleSimilarity" />
          <span>{{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.LLM_SIMILARITY') }}</span>
        </div>
      </div>
    </section>
    <section class="pt-3 mt-4 border-t border-n-slate-3">
      <h4 class="mb-2 text-xs font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.GAP_FEATURE.SECTION_DEEP') }}
      </h4>
      <div class="flex flex-wrap items-end gap-3">
        <div class="flex items-center gap-2 pb-2 text-xs text-n-slate-11">
          <Switch v-model="fix.deepResearch" />
          <span>{{
            t('AI_TOOLS_SETTINGS.KNOWLEDGE_GAPS.FIX.DEEP_RESEARCH')
          }}</span>
        </div>
      </div>
    </section>
    <Button
      sm
      class="mt-3"
      :label="t('AI_TOOLS_SETTINGS.GAP_FEATURE.SAVE')"
      :is-loading="isSaving"
      :disabled="isLoading"
      @click="save"
    />
  </div>
</template>
