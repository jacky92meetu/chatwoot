<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import {
  n8nHubConfigsAPI,
  aiCreditsAPI,
  aiQuotaAPI,
} from 'dashboard/api/n8nSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const SETTING = 'package_limit';
const LIMIT_KEYS = [
  'spokes',
  'spoke_imports',
  'rag_sources',
  'rag_pages',
  'rag_reindex_tokens_per_credit',
];
const form = reactive({ ai_quota_mode: 'cycle', credit_expiry_days: '' });
const rows = ref([]);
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
const findRow = () =>
  rows.value.find(row => row.name === SETTING && row.config_type === 'setting');
const settingValues = () => {
  const row = findRow();
  const config = row?.value ?? row?.default_value;
  return config?.value && typeof config.value === 'object' ? config.value : {};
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
    const { data } = await n8nHubConfigsAPI.get();
    rows.value = data || [];
    const values = settingValues();
    LIMIT_KEYS.forEach(key => {
      const keepZero =
        key === 'rag_reindex_tokens_per_credit' && values[key] === 0;
      form[key] =
        (values[key] === 0 && !keepZero) || values[key] == null
          ? ''
          : values[key];
    });
    form.ai_replies_month =
      Number(values.ai_replies_month) > 0 ? values.ai_replies_month : '';
    form.ai_quota_mode = values.ai_quota_mode || 'cycle';
    form.credit_expiry_days = values.credit_expiry_days || '';
    await loadQuota();
    if (setCreditsTarget.value === '') {
      setCreditsTarget.value = String(quota.value.remaining ?? 0);
    }
  } catch {
    rows.value = [];
  } finally {
    isLoading.value = false;
  }
};

const buildValues = () => {
  const values = { ...settingValues() };
  LIMIT_KEYS.forEach(key => {
    const number = Number(form[key]);
    const isZeroAllowed =
      key === 'rag_reindex_tokens_per_credit' &&
      form[key] !== '' &&
      number === 0;
    if (Number.isFinite(number) && (number > 0 || isZeroAllowed))
      values[key] = number;
    else delete values[key];
  });
  values.ai_quota_mode = form.ai_quota_mode;
  const replies = Number(form.ai_replies_month);
  if (Number.isFinite(replies) && replies > 0)
    values.ai_replies_month = replies;
  else delete values.ai_replies_month;
  delete values.rag_reindex_attempts;
  const expiry = Number(form.credit_expiry_days);
  if (Number.isFinite(expiry) && expiry > 0) values.credit_expiry_days = expiry;
  else delete values.credit_expiry_days;
  return values;
};

const save = async () => {
  isSaving.value = true;
  try {
    const config = { name: SETTING, type: 'setting', value: buildValues() };
    const body = {
      name: SETTING,
      config_type: 'setting',
      description: 'Per-account package limits. 0 or blank means unlimited.',
      value: config,
      default_value: config,
      is_active: true,
    };
    const row = findRow();
    if (row) await n8nHubConfigsAPI.update(row.id, { n8n_hub_config: body });
    else await n8nHubConfigsAPI.create({ n8n_hub_config: body });
    await load();
    useAlert(t('N8N_SETTINGS.LIMITS.SAVED'));
  } catch (error) {
    useAlert(error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR'));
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
    useAlert(t('N8N_SETTINGS.LIMITS.TOPUP_SAVED'));
  } catch (error) {
    useAlert(error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR'));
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
    useAlert(t('N8N_SETTINGS.LIMITS.SET_CREDITS_SAVED'));
  } catch (error) {
    useAlert(error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR'));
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
          {{ t('N8N_SETTINGS.LIMITS.TITLE') }}
        </p>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.LIMITS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('N8N_SETTINGS.LIMITS.SAVE')"
        :is-loading="isSaving"
        :disabled="isSaving || isLoading"
        @click="save"
      />
    </div>
    <div class="grid grid-cols-1 gap-3 mt-3 md:grid-cols-3">
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.LIMITS.MODE') }}
        <div class="relative">
          <select
            v-model="form.ai_quota_mode"
            class="appearance-none bg-none w-full pl-3 py-2 pr-9 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          >
            <option value="cycle">
              {{ t('N8N_SETTINGS.LIMITS.MODE_CYCLE') }}
            </option>
            <option value="credit">
              {{ t('N8N_SETTINGS.LIMITS.MODE_CREDIT') }}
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
        {{ t('N8N_SETTINGS.LIMITS.EXPIRY_DAYS') }}
        <input
          v-model="form.credit_expiry_days"
          type="number"
          min="0"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          :placeholder="t('N8N_SETTINGS.LIMITS.EXPIRY_PLACEHOLDER')"
        />
      </label>
    </div>
    <div class="grid grid-cols-1 gap-3 mt-3 md:grid-cols-3">
      <label
        v-for="key in LIMIT_KEYS"
        :key="key"
        class="flex flex-col gap-1 text-xs text-n-slate-11"
      >
        {{ t(`N8N_SETTINGS.LIMITS.KEYS.${key}`) }}
        <input
          v-model="form[key]"
          type="number"
          :min="0"
          step="1"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          :placeholder="
            key === 'rag_reindex_tokens_per_credit'
              ? String(defaultTokensPerCredit)
              : t('N8N_SETTINGS.LIMITS.PLACEHOLDER_ZERO')
          "
        />
      </label>
    </div>
    <div
      v-if="form.ai_quota_mode === 'cycle'"
      class="grid grid-cols-1 gap-3 mt-3 md:grid-cols-3"
    >
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.LIMITS.KEYS.ai_replies_month') }}
        <input
          v-model="form.ai_replies_month"
          type="number"
          min="0"
          step="1"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          :placeholder="t('N8N_SETTINGS.LIMITS.PLACEHOLDER_ZERO')"
        />
      </label>
    </div>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{
        t('N8N_SETTINGS.LIMITS.UNLIMITED_HINT', {
          default: formatTokens(defaultTokensPerCredit),
        })
      }}
    </p>
    <p
      v-if="effectiveTokensPerCredit !== 0"
      class="mt-1 mb-0 text-xs text-n-slate-11"
    >
      {{
        t('N8N_SETTINGS.LIMITS.REINDEX_HINT', {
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
          t('N8N_SETTINGS.LIMITS.CREDIT_BALANCE', {
            count: quota.remaining || 0,
          })
        }}
      </p>
      <div class="grid grid-cols-1 gap-3 md:grid-cols-3">
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.LIMITS.TOPUP_AMOUNT') }}
          <input
            v-model="topUpAmount"
            type="number"
            min="1"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            :placeholder="t('N8N_SETTINGS.LIMITS.TOPUP_AMOUNT_PLACEHOLDER')"
          />
        </label>
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.LIMITS.TOPUP_EXPIRY') }}
          <input
            v-model="topUpExpiryDays"
            type="number"
            min="0"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            :placeholder="t('N8N_SETTINGS.LIMITS.TOPUP_EXPIRY_PLACEHOLDER')"
          />
        </label>
        <div class="flex items-end">
          <Button
            size="sm"
            :label="t('N8N_SETTINGS.LIMITS.TOPUP_BUTTON')"
            :is-loading="isToppingUp"
            :disabled="isToppingUp"
            @click="topUp"
          />
        </div>
      </div>
      <div class="pt-3 mt-3 border-t border-n-weak">
        <p class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('N8N_SETTINGS.LIMITS.SET_CREDITS_TITLE') }}
        </p>
        <p class="mb-2 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.LIMITS.SET_CREDITS_HINT') }}
        </p>
        <div class="grid grid-cols-1 gap-3 md:grid-cols-3">
          <label class="flex flex-col gap-1 text-xs text-n-slate-11">
            {{ t('N8N_SETTINGS.LIMITS.SET_CREDITS_AMOUNT') }}
            <input
              v-model="setCreditsTarget"
              type="number"
              step="1"
              class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              :placeholder="t('N8N_SETTINGS.LIMITS.SET_CREDITS_PLACEHOLDER')"
            />
          </label>
          <div class="flex items-end">
            <Button
              size="sm"
              :label="t('N8N_SETTINGS.LIMITS.SET_CREDITS_BUTTON')"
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
