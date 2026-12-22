<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsActionChargesAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const KEYS = [
  'spoke_describe',
  'reply_suggestion',
  'gap_suggest',
  'gap_faq_test',
  'gap_draft_test',
  'playground',
];
const canEdit = computed(() => !!aiToolsActionChargesAPI.superAdminAccountId);
const charges = ref({});
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  const current = data?.charges || {};
  charges.value = KEYS.reduce((result, key) => {
    result[key] = current[key] ?? 0;
    return result;
  }, {});
};

const load = async () => {
  if (!canEdit.value) return;
  isLoading.value = true;
  try {
    const { data } = await aiToolsActionChargesAPI.getSettings();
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
    const { data } = await aiToolsActionChargesAPI.updateSettings({
      charges: charges.value,
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.ACTION_CHARGES.SAVED'));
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
    v-if="canEdit"
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
  >
    <h3 class="mb-1 text-base font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.ACTION_CHARGES.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.ACTION_CHARGES.DESCRIPTION') }}
    </p>
    <div class="grid grid-cols-1 gap-3 mb-3 md:grid-cols-2">
      <label
        v-for="key in KEYS"
        :key="key"
        class="flex flex-col gap-1 text-xs text-n-slate-11"
      >
        {{ t(`AI_TOOLS_SETTINGS.ACTION_CHARGES.LABELS.${key}`) }}
        <input
          v-model.number="charges[key]"
          type="number"
          min="0"
          max="1000"
          step="1"
          class="!mb-0 w-40"
        />
      </label>
    </div>
    <Button
      sm
      :label="t('AI_TOOLS_SETTINGS.ACTION_CHARGES.SAVE')"
      :is-loading="isSaving"
      :disabled="isLoading"
      @click="save"
    />
  </div>
</template>
