<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nGapFeatureAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const fixEnabled = ref(true);
const autoFixEnabled = ref(true);
const approveCharge = ref(0);
const fix = ref({
  model: '',
  maxAutoPerDay: 50,
  hybridSearch: false,
  deepResearch: false,
  deepModel: '',
});
const spend = ref(null);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const apply = data => {
  if (data.analysis_cost_usd !== undefined) spend.value = data;
  fixEnabled.value = data.gap_fix_enabled !== false;
  autoFixEnabled.value = data.gap_auto_fix_enabled !== false;
  approveCharge.value = data.approve_charge_credits ?? 0;
  fix.value = { ...fix.value, ...(data.settings || {}) };
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nGapFeatureAPI.getSettings();
    apply(data);
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nGapFeatureAPI.updateSettings({
      gap_fix_enabled: fixEnabled.value,
      gap_auto_fix_enabled: autoFixEnabled.value,
      approve_charge_credits:
        approveCharge.value === '' ? 0 : approveCharge.value,
      settings: fix.value,
    });
    apply(data);
    useAlert(t('N8N_SETTINGS.GAP_FEATURE.SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

onMounted(load);
</script>

<template>
  <div
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    :class="{ 'opacity-60': isLoading }"
  >
    <h3 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('N8N_SETTINGS.GAP_FEATURE.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.GAP_FEATURE.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <label class="flex items-center gap-2 text-sm text-n-slate-12">
        <input v-model="fixEnabled" type="checkbox" class="!mb-0" />
        {{ t('N8N_SETTINGS.GAP_FEATURE.FIX_ENABLED') }}
      </label>
      <label class="flex items-center gap-2 text-sm text-n-slate-12">
        <input
          v-model="autoFixEnabled"
          type="checkbox"
          class="!mb-0"
          :disabled="!fixEnabled"
        />
        {{ t('N8N_SETTINGS.GAP_FEATURE.AUTO_FIX_ENABLED') }}
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.GAP_FEATURE.APPROVE_CHARGE') }}
        <input
          v-model.number="approveCharge"
          type="number"
          min="0"
          max="1000"
          step="1"
          class="!mb-0 w-32"
        />
      </label>
    </div>
    <p v-if="spend" class="mt-3 mb-0 text-xs text-n-slate-11">
      {{
        t('N8N_SETTINGS.GAP_FEATURE.SPEND', {
          cost: spend.analysis_cost_usd.toFixed(5),
          count: spend.analyses_count,
          credits: spend.credits_charged,
        })
      }}
    </p>
    <div class="grid gap-3 mt-4 md:grid-cols-2">
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.MODEL') }}
        <input v-model="fix.model" type="text" />
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.MAX_AUTO') }}
        <input v-model.number="fix.maxAutoPerDay" type="number" min="1" />
      </label>
      <div class="flex flex-col gap-2 text-xs text-n-slate-11">
        <label class="flex items-center gap-2">
          <input v-model="fix.hybridSearch" type="checkbox" class="!mb-0" />
          {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.HYBRID_SEARCH') }}
        </label>
        <label class="flex items-center gap-2">
          <input v-model="fix.deepResearch" type="checkbox" class="!mb-0" />
          {{ t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.DEEP_RESEARCH') }}
        </label>
        <input
          v-if="fix.deepResearch"
          v-model="fix.deepModel"
          type="text"
          :placeholder="t('N8N_SETTINGS.KNOWLEDGE_GAPS.FIX.DEEP_MODEL')"
        />
      </div>
    </div>
    <Button
      sm
      class="mt-3"
      :label="t('N8N_SETTINGS.GAP_FEATURE.SAVE')"
      :is-loading="isSaving"
      :disabled="isLoading"
      @click="save"
    />
  </div>
</template>
