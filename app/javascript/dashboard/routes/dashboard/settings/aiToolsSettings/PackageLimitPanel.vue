<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import {
  aiToolsPackageLimitSettingsAPI,
  aiCreditsAPI,
  aiQuotaAPI,
} from 'dashboard/api/aiToolsSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const LIMIT_KEYS = [
  'spokes',
  'rag_sources',
  'rag_pages',
  'keyword_rules',
  'rag_reindex_tokens_per_credit',
];
const DEFAULT_LIMITS = { keyword_rules: 100 };
const ZERO_ALLOWED_KEYS = ['rag_reindex_tokens_per_credit', 'keyword_rules'];
const form = reactive({
  ai_quota_mode: 'cycle',
  credit_expiry_days: '',
  billing_cycle_day: 1,
  billing_timezone: 'UTC',
  billing_cycle_anchor_on: '',
  billing_period_start_on: '',
  billing_period_end_on: '',
  credit_expires_on: '',
});
let initialCreditExpiresOn = '';
const timezones = ref([]);
const values = ref({});
const quota = ref({});
const topUpAmount = ref('');
const topUpExpiryDays = ref('');
const setCreditsTarget = ref('');
const isLoading = ref(false);
const isSaving = ref(false);
const isToppingUp = ref(false);
const isSettingCredits = ref(false);

const defaultTokensPerCredit = computed(
  () => quota.value.rag_reindex_quota?.default_tokens_per_credit || ''
);
const effectiveTokensPerCredit = computed(() => {
  const entered = Number(form.rag_reindex_tokens_per_credit);
  if (form.rag_reindex_tokens_per_credit !== '' && entered === 0) return 0;
  return entered > 0 ? entered : defaultTokensPerCredit.value;
});
const formatTokens = value =>
  value === '' ? '' : Number(value).toLocaleString();
const settingValues = () =>
  values.value && typeof values.value === 'object' ? values.value : {};
const placeholderFor = key => {
  if (key === 'rag_reindex_tokens_per_credit')
    return String(defaultTokensPerCredit.value);
  if (DEFAULT_LIMITS[key] != null) return String(DEFAULT_LIMITS[key]);
  return t('AI_TOOLS_SETTINGS.LIMITS.PLACEHOLDER_ZERO');
};

const loadQuota = async () => {
  try {
    const { data } = await aiQuotaAPI.get();
    quota.value = data || {};
  } catch {
    quota.value = {};
  }
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsPackageLimitSettingsAPI.getSettings();
    values.value = data?.values || {};
    timezones.value = data?.billing_timezones || [];
    const current = settingValues();
    LIMIT_KEYS.forEach(key => {
      const keepZero = ZERO_ALLOWED_KEYS.includes(key) && current[key] === 0;
      if (current[key] == null) {
        form[key] = DEFAULT_LIMITS[key] ?? '';
      } else {
        form[key] = current[key] === 0 && !keepZero ? '' : current[key];
      }
    });
    form.ai_replies_month =
      Number(current.ai_replies_month) > 0 ? current.ai_replies_month : '';
    form.ai_quota_mode = current.ai_quota_mode || 'cycle';
    form.credit_expiry_days = current.credit_expiry_days || '';
    form.billing_cycle_day = current.billing_cycle_day || 1;
    form.billing_timezone = current.billing_timezone || 'UTC';
    form.billing_cycle_anchor_on = current.billing_cycle_anchor_on || '';
    form.billing_period_start_on = current.billing_period_start_on || '';
    form.billing_period_end_on = current.billing_period_end_on || '';
    form.credit_expires_on = data?.credit_expires_on || '';
    initialCreditExpiresOn = form.credit_expires_on;
    await loadQuota();
    if (setCreditsTarget.value === '') {
      setCreditsTarget.value = String(quota.value.remaining ?? 0);
    }
  } catch {
    values.value = {};
  } finally {
    isLoading.value = false;
  }
};

const buildValues = () => {
  const payload = { ...settingValues() };
  LIMIT_KEYS.forEach(key => {
    const number = Number(form[key]);
    const isZeroAllowed =
      ZERO_ALLOWED_KEYS.includes(key) && form[key] !== '' && number === 0;
    if (Number.isFinite(number) && (number > 0 || isZeroAllowed))
      payload[key] = number;
    else delete payload[key];
  });
  payload.ai_quota_mode = form.ai_quota_mode;
  const replies = Number(form.ai_replies_month);
  if (Number.isFinite(replies) && replies > 0)
    payload.ai_replies_month = replies;
  else delete payload.ai_replies_month;
  delete payload.rag_reindex_attempts;
  const expiry = Number(form.credit_expiry_days);
  if (Number.isFinite(expiry) && expiry > 0)
    payload.credit_expiry_days = expiry;
  else delete payload.credit_expiry_days;
  const cycleDay = Number(form.billing_cycle_day);
  payload.billing_cycle_day =
    Number.isInteger(cycleDay) && cycleDay >= 1 && cycleDay <= 28
      ? cycleDay
      : '';
  payload.billing_timezone = form.billing_timezone || '';
  payload.billing_cycle_anchor_on = form.billing_cycle_anchor_on || '';
  payload.billing_period_start_on = form.billing_period_start_on || '';
  payload.billing_period_end_on = form.billing_period_end_on || '';
  if (
    form.credit_expires_on &&
    form.credit_expires_on !== initialCreditExpiresOn
  )
    payload.credit_expires_on = form.credit_expires_on;
  return payload;
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await aiToolsPackageLimitSettingsAPI.updateSettings({
      values: buildValues(),
    });
    values.value = data?.values || values.value;
    await load();
    useAlert(t('AI_TOOLS_SETTINGS.LIMITS.SAVED'));
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    isSaving.value = false;
  }
};

const topUp = async () => {
  const amount = Number(topUpAmount.value);
  if (!Number.isFinite(amount) || amount <= 0) return;

  isToppingUp.value = true;
  try {
    await aiCreditsAPI.create({
      ai_credit: {
        amount,
        expires_in_days: topUpExpiryDays.value
          ? Number(topUpExpiryDays.value)
          : null,
        note: 'Superadmin top-up',
      },
    });
    topUpAmount.value = '';
    await load();
    useAlert(t('AI_TOOLS_SETTINGS.LIMITS.TOPUP_SAVED'));
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    isToppingUp.value = false;
  }
};

const setCredits = async () => {
  if (setCreditsTarget.value === '') return;

  const target = Number(setCreditsTarget.value);
  if (!Number.isFinite(target)) return;

  isSettingCredits.value = true;
  try {
    await aiCreditsAPI.set({
      ai_credit_set: {
        target_balance: target,
        note: 'Superadmin set credits',
      },
    });
    await load();
    useAlert(t('AI_TOOLS_SETTINGS.LIMITS.SET_CREDITS_SAVED'));
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    isSettingCredits.value = false;
  }
};

const { startRefetching } = useLiveRefresh(loadQuota, 15000);
useEmitter(AI_USAGE_CHANGED, loadQuota);

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <div class="p-4 mb-4 border rounded-xl border-n-weak">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <p class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.LIMITS.TITLE') }}
        </p>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.LIMITS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('AI_TOOLS_SETTINGS.LIMITS.SAVE')"
        :is-loading="isSaving"
        :disabled="isSaving || isLoading"
        @click="save"
      />
    </div>
    <div class="grid grid-cols-1 gap-3 mt-3 md:grid-cols-3">
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.MODE') }}
        <div class="relative">
          <select
            v-model="form.ai_quota_mode"
            class="appearance-none bg-none w-full pl-3 py-2 pr-9 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          >
            <option value="cycle">
              {{ t('AI_TOOLS_SETTINGS.LIMITS.MODE_CYCLE') }}
            </option>
            <option value="credit">
              {{ t('AI_TOOLS_SETTINGS.LIMITS.MODE_CREDIT') }}
            </option>
          </select>
          <span
            class="absolute inset-y-0 my-auto pointer-events-none right-3 i-lucide-chevron-down size-4 text-n-slate-11"
          />
        </div>
      </label>
      <label
        v-if="form.ai_quota_mode === 'credit'"
        class="flex flex-col gap-1 text-xs text-n-slate-11"
      >
        {{ t('AI_TOOLS_SETTINGS.LIMITS.EXPIRY_DAYS') }}
        <input
          v-model="form.credit_expiry_days"
          type="number"
          min="0"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          :placeholder="t('AI_TOOLS_SETTINGS.LIMITS.EXPIRY_PLACEHOLDER')"
        />
      </label>
      <label
        v-if="form.ai_quota_mode === 'credit'"
        class="flex flex-col gap-1 text-xs text-n-slate-11"
      >
        {{ t('AI_TOOLS_SETTINGS.LIMITS.CREDIT_EXPIRES_ON') }}
        <input
          v-model="form.credit_expires_on"
          type="date"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
        />
      </label>
    </div>
    <p
      v-if="form.ai_quota_mode === 'credit'"
      class="mt-2 mb-0 text-xs text-n-slate-11"
    >
      {{ t('AI_TOOLS_SETTINGS.LIMITS.CREDIT_EXPIRES_ON_HINT') }}
    </p>
    <div class="grid grid-cols-1 gap-3 mt-3 md:grid-cols-3">
      <label
        v-for="key in LIMIT_KEYS"
        :key="key"
        class="flex flex-col gap-1 text-xs text-n-slate-11"
      >
        {{ t(`AI_TOOLS_SETTINGS.LIMITS.KEYS.${key}`) }}
        <input
          v-model="form[key]"
          type="number"
          :min="0"
          step="1"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          :placeholder="placeholderFor(key)"
        />
      </label>
    </div>
    <div
      v-if="form.ai_quota_mode === 'cycle'"
      class="grid grid-cols-1 gap-3 mt-3 md:grid-cols-3"
    >
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.KEYS.ai_replies_month') }}
        <input
          v-model="form.ai_replies_month"
          type="number"
          min="0"
          step="1"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          :placeholder="t('AI_TOOLS_SETTINGS.LIMITS.PLACEHOLDER_ZERO')"
        />
      </label>
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_CYCLE_DAY') }}
        <input
          v-model.number="form.billing_cycle_day"
          type="number"
          min="1"
          max="28"
          step="1"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
        />
      </label>
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_TIMEZONE') }}
        <select
          v-model="form.billing_timezone"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
        >
          <option v-for="zone in timezones" :key="zone" :value="zone">
            {{ zone }}
          </option>
        </select>
      </label>
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_PERIOD_START') }}
        <input
          v-model="form.billing_period_start_on"
          type="date"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
        />
      </label>
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_PERIOD_END') }}
        <input
          v-model="form.billing_period_end_on"
          type="date"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
        />
      </label>
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_CYCLE_ANCHOR') }}
        <input
          v-model="form.billing_cycle_anchor_on"
          type="date"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
        />
      </label>
      <p class="mt-2 mb-0 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_PERIOD_HINT') }}
      </p>
      <p class="mt-2 mb-0 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_CYCLE_ANCHOR_HINT') }}
      </p>
      <p class="mt-2 mb-0 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.LIMITS.BILLING_CYCLE_HINT') }}
      </p>
    </div>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{
        t('AI_TOOLS_SETTINGS.LIMITS.UNLIMITED_HINT', {
          default: formatTokens(defaultTokensPerCredit),
        })
      }}
    </p>
    <p
      v-if="effectiveTokensPerCredit !== 0"
      class="mt-1 mb-0 text-xs text-n-slate-11"
    >
      {{
        t('AI_TOOLS_SETTINGS.LIMITS.REINDEX_HINT', {
          per: formatTokens(effectiveTokensPerCredit),
        })
      }}
    </p>
    <div
      v-if="form.ai_quota_mode === 'credit'"
      class="p-3 mt-3 border rounded-lg border-n-weak bg-n-alpha-black1"
    >
      <p class="mb-2 text-sm font-medium text-n-slate-12">
        {{
          t('AI_TOOLS_SETTINGS.LIMITS.CREDIT_BALANCE', {
            count: quota.remaining || 0,
          })
        }}
      </p>
      <div class="grid grid-cols-1 gap-3 md:grid-cols-3">
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.LIMITS.TOPUP_AMOUNT') }}
          <input
            v-model="topUpAmount"
            type="number"
            min="1"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            :placeholder="
              t('AI_TOOLS_SETTINGS.LIMITS.TOPUP_AMOUNT_PLACEHOLDER')
            "
          />
        </label>
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.LIMITS.TOPUP_EXPIRY') }}
          <input
            v-model="topUpExpiryDays"
            type="number"
            min="0"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            :placeholder="
              t('AI_TOOLS_SETTINGS.LIMITS.TOPUP_EXPIRY_PLACEHOLDER')
            "
          />
        </label>
        <div class="flex items-end">
          <Button
            size="sm"
            :label="t('AI_TOOLS_SETTINGS.LIMITS.TOPUP_BUTTON')"
            :is-loading="isToppingUp"
            :disabled="isToppingUp"
            @click="topUp"
          />
        </div>
      </div>
      <div class="pt-3 mt-3 border-t border-n-weak">
        <p class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.LIMITS.SET_CREDITS_TITLE') }}
        </p>
        <p class="mb-2 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.LIMITS.SET_CREDITS_HINT') }}
        </p>
        <div class="grid grid-cols-1 gap-3 md:grid-cols-3">
          <label class="flex flex-col gap-1 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.LIMITS.SET_CREDITS_AMOUNT') }}
            <input
              v-model="setCreditsTarget"
              type="number"
              step="1"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              :placeholder="
                t('AI_TOOLS_SETTINGS.LIMITS.SET_CREDITS_PLACEHOLDER')
              "
            />
          </label>
          <div class="flex items-end">
            <Button
              size="sm"
              :label="t('AI_TOOLS_SETTINGS.LIMITS.SET_CREDITS_BUTTON')"
              :is-loading="isSettingCredits"
              :disabled="isSettingCredits"
              @click="setCredits"
            />
          </div>
        </div>
      </div>
    </div>
  </div>
</template>
