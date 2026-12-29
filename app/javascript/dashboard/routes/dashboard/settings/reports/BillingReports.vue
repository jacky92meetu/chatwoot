<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import ReportsAPI from 'dashboard/api/reports';
import ReportHeader from './components/ReportHeader.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const cycles = ref([]);
const selected = ref(null);
const isLoading = ref(false);
const isDetailLoading = ref(false);

const formatNumber = value => Number(value || 0).toLocaleString();
const formatDate = value =>
  value ? new Date(value).toLocaleDateString() : '—';
const formatMoney = (value, currency) =>
  new Intl.NumberFormat(undefined, { style: 'currency', currency }).format(
    Number(value || 0)
  );
const statusLabel = status => t(`BILLING_REPORTS.STATUS.${status || 'closed'}`);
const featureLabel = key => t(`BILLING_REPORTS.FEATURES.${key}`);

const detail = computed(() => selected.value?.detail || null);

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await ReportsAPI.getBillingCycles();
    cycles.value = data.cycles || [];
  } catch {
    useAlert(t('BILLING_REPORTS.LOAD_ERROR'));
  } finally {
    isLoading.value = false;
  }
};

const openCycle = async cycle => {
  isDetailLoading.value = true;
  try {
    const { data } = await ReportsAPI.getBillingCycle(cycle.id);
    selected.value = data.cycle;
  } catch {
    useAlert(t('BILLING_REPORTS.LOAD_ERROR'));
  } finally {
    isDetailLoading.value = false;
  }
};

const closeDetail = () => {
  selected.value = null;
};

onMounted(load);
</script>

<template>
  <!-- eslint-disable vue/no-bare-strings-in-template -->
  <ReportHeader
    :header-title="t('BILLING_REPORTS.HEADER')"
    :header-description="t('BILLING_REPORTS.DESCRIPTION')"
  />
  <div class="flex flex-col gap-4 pb-6">
    <div v-if="isLoading" class="flex justify-center py-10">
      <Spinner />
    </div>

    <template v-else-if="selected && detail">
      <div class="flex items-center justify-between gap-3">
        <div>
          <h2 class="mb-0 text-lg font-medium text-n-slate-12">
            {{ t('BILLING_REPORTS.DETAIL.TITLE') }} #{{ selected.id }}
          </h2>
          <p class="mb-0 text-xs text-n-slate-11">
            {{ formatDate(selected.period_start_date) }} →
            {{ formatDate(selected.period_end_date) }} ·
            {{ statusLabel(selected.status) }}
          </p>
        </div>
        <Button
          faded
          slate
          sm
          icon="i-lucide-arrow-left"
          :label="t('BILLING_REPORTS.BACK')"
          @click="closeDetail"
        />
      </div>

      <div class="grid grid-cols-1 gap-3 md:grid-cols-2 xl:grid-cols-4">
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-1 text-xs text-n-slate-11">
            {{ t('BILLING_REPORTS.DETAIL.PACKAGE') }}
          </p>
          <p class="mb-0 font-medium text-n-slate-12">
            {{ selected.package_name || '—' }}
          </p>
        </div>
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-1 text-xs text-n-slate-11">
            {{ t('BILLING_REPORTS.DETAIL.USED') }}
          </p>
          <p class="mb-0 font-medium text-n-slate-12">
            {{ formatNumber(selected.credits_used) }}
            <span class="text-xs font-normal text-n-slate-11">
              /
              {{
                selected.credits_limit
                  ? formatNumber(selected.credits_limit)
                  : t('AI_USAGE_REPORTS.CARDS.UNLIMITED')
              }}
            </span>
          </p>
        </div>
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-1 text-xs text-n-slate-11">
            {{ t('BILLING_REPORTS.DETAIL.REMAINING') }}
          </p>
          <p class="mb-0 font-medium text-n-slate-12">
            {{
              selected.credits_remaining === null
                ? '—'
                : formatNumber(selected.credits_remaining)
            }}
          </p>
        </div>
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-1 text-xs text-n-slate-11">
            {{ t('BILLING_REPORTS.DETAIL.RAG_TOKENS') }}
          </p>
          <p class="mb-0 font-medium text-n-slate-12">
            {{ formatNumber(selected.rag_tokens) }}
          </p>
        </div>
      </div>

      <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
        <p class="mb-3 text-sm font-medium text-n-slate-12">
          {{ t('BILLING_REPORTS.DETAIL.FEATURES') }}
        </p>
        <div class="overflow-x-auto">
          <table class="w-full text-sm text-left">
            <thead class="text-xs text-n-slate-11">
              <tr>
                <th class="pb-2 font-medium">
                  {{ t('BILLING_REPORTS.DETAIL.FEATURE') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('BILLING_REPORTS.DETAIL.COUNT') }}
                </th>
                <th class="pb-2 font-medium text-right">
                  {{ t('BILLING_REPORTS.DETAIL.CREDITS') }}
                </th>
              </tr>
            </thead>
            <tbody>
              <tr
                v-for="row in detail.features"
                :key="row.key"
                class="border-t border-n-weak"
              >
                <td class="py-2">{{ featureLabel(row.key) }}</td>
                <td class="py-2 text-right">
                  {{ formatNumber(row.tokens ?? row.count) }}
                  <span v-if="row.tokens" class="text-xs text-n-slate-11">
                    tokens</span
                  >
                </td>
                <td class="py-2 text-right">{{ formatNumber(row.credits) }}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <div class="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-3 text-sm font-medium text-n-slate-12">
            {{ t('BILLING_REPORTS.DETAIL.RENEWALS') }}
          </p>
          <p
            v-if="!detail.renewals.length"
            class="mb-0 text-sm text-n-slate-11"
          >
            {{ t('BILLING_REPORTS.DETAIL.NO_RENEWALS') }}
          </p>
          <div
            v-for="item in detail.renewals"
            :key="item.id"
            class="py-2 text-sm border-t border-n-weak"
          >
            <div>{{ item.reason }} · {{ formatDate(item.renewed_at) }}</div>
            <div class="text-xs text-n-slate-11">
              {{ formatDate(item.period_start) }} →
              {{ formatDate(item.period_end_date || item.period_end) }} ·
              {{ t('BILLING_REPORTS.DETAIL.CREDITS_BEFORE') }}:
              {{ formatNumber(item.ai_used_before) }}
            </div>
          </div>
        </div>
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-3 text-sm font-medium text-n-slate-12">
            {{ t('BILLING_REPORTS.DETAIL.CREDIT_HISTORY') }}
          </p>
          <p
            v-if="!detail.credit_transactions.length"
            class="mb-0 text-sm text-n-slate-11"
          >
            {{ t('BILLING_REPORTS.DETAIL.NO_CREDIT_HISTORY') }}
          </p>
          <div
            v-for="tx in detail.credit_transactions"
            :key="tx.id"
            class="flex justify-between gap-2 py-2 text-sm border-t border-n-weak"
          >
            <span>{{ formatDate(tx.created_at) }} · {{ tx.reason }}</span>
            <span :class="tx.delta > 0 ? 'text-n-teal-10' : 'text-n-slate-12'"
              >{{ tx.delta > 0 ? '+' : '' }}{{ formatNumber(tx.delta) }}</span
            >
          </div>
        </div>
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-3 text-sm font-medium text-n-slate-12">
            {{ t('BILLING_REPORTS.DETAIL.INVOICES') }}
          </p>
          <p
            v-if="!detail.invoices.length"
            class="mb-0 text-sm text-n-slate-11"
          >
            {{ t('BILLING_REPORTS.DETAIL.NO_INVOICES') }}
          </p>
          <div
            v-for="invoice in detail.invoices"
            :key="invoice.id"
            class="flex justify-between gap-2 py-2 text-sm border-t border-n-weak"
          >
            <span
              >{{ invoice.invoice_number }} ·
              {{ statusLabel(invoice.status) }}</span
            >
            <span>{{ formatMoney(invoice.total, invoice.currency) }}</span>
          </div>
        </div>
        <div class="p-4 border rounded-xl border-n-weak bg-n-solid-1">
          <p class="mb-3 text-sm font-medium text-n-slate-12">
            {{ t('BILLING_REPORTS.DETAIL.PAYMENTS') }}
          </p>
          <p
            v-if="!detail.payments.length"
            class="mb-0 text-sm text-n-slate-11"
          >
            {{ t('BILLING_REPORTS.DETAIL.NO_PAYMENTS') }}
          </p>
          <div
            v-for="payment in detail.payments"
            :key="payment.id"
            class="flex justify-between gap-2 py-2 text-sm border-t border-n-weak"
          >
            <span
              >{{ formatDate(payment.paid_at) }} · {{ payment.method }} ·
              {{ payment.status }}</span
            >
            <span>{{ formatMoney(payment.amount, payment.currency) }}</span>
          </div>
        </div>
      </div>
    </template>

    <template v-else>
      <div
        v-if="!cycles.length"
        class="py-10 text-center text-sm text-n-slate-11"
      >
        {{ t('BILLING_REPORTS.EMPTY') }}
      </div>
      <div
        v-else
        class="overflow-x-auto border rounded-xl border-n-weak bg-n-solid-1"
      >
        <table class="w-full text-sm text-left">
          <thead class="text-xs text-n-slate-11">
            <tr>
              <th class="p-3 font-medium">
                {{ t('BILLING_REPORTS.TABLE.CYCLE') }}
              </th>
              <th class="p-3 font-medium">
                {{ t('BILLING_REPORTS.TABLE.PERIOD') }}
              </th>
              <th class="p-3 font-medium">
                {{ t('BILLING_REPORTS.TABLE.STATUS') }}
              </th>
              <th class="p-3 font-medium">
                {{ t('BILLING_REPORTS.TABLE.PACKAGE') }}
              </th>
              <th class="p-3 font-medium text-right">
                {{ t('BILLING_REPORTS.TABLE.USED') }}
              </th>
              <th class="p-3 font-medium text-right">
                {{ t('BILLING_REPORTS.TABLE.REMAINING') }}
              </th>
              <th class="p-3 font-medium text-right">
                {{ t('BILLING_REPORTS.TABLE.RAG_TOKENS') }}
              </th>
              <th class="p-3 font-medium text-right">
                {{ t('BILLING_REPORTS.TABLE.PAYMENTS') }}
              </th>
              <th class="p-3 font-medium text-right">
                {{ t('BILLING_REPORTS.TABLE.ACTIONS') }}
              </th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="cycle in cycles"
              :key="cycle.id"
              class="border-t border-n-weak cursor-pointer hover:bg-n-alpha-1"
              @click="openCycle(cycle)"
            >
              <td class="p-3 font-medium">#{{ cycle.id }}</td>
              <td class="p-3">
                {{ formatDate(cycle.period_start_date) }} →
                {{ formatDate(cycle.period_end_date) }}
              </td>
              <td class="p-3">{{ statusLabel(cycle.status) }}</td>
              <td class="p-3">{{ cycle.package_name || '—' }}</td>
              <td class="p-3 text-right">
                {{ formatNumber(cycle.credits_used) }} /
                {{
                  cycle.credits_limit ? formatNumber(cycle.credits_limit) : '∞'
                }}
              </td>
              <td class="p-3 text-right">
                {{
                  cycle.credits_remaining === null
                    ? '—'
                    : formatNumber(cycle.credits_remaining)
                }}
              </td>
              <td class="p-3 text-right">
                {{ formatNumber(cycle.rag_tokens) }}
              </td>
              <td class="p-3 text-right">
                {{ formatMoney(cycle.payment_total, cycle.currency) }}
              </td>
              <td class="p-3 text-right" @click.stop>
                <Button
                  faded
                  slate
                  sm
                  icon="i-lucide-eye"
                  :label="t('BILLING_REPORTS.DETAIL.TITLE')"
                  @click="openCycle(cycle)"
                />
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </template>
    <div v-if="isDetailLoading" class="text-center text-xs text-n-slate-11">
      Loading…
    </div>
  </div>
</template>
