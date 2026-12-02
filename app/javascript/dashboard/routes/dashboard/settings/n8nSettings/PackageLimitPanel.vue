<script setup>
import { onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nHubConfigsAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const SETTING = 'package_limit';
const LIMIT_KEYS = [
  'spokes',
  'spoke_imports',
  'rag_sources',
  'rag_pages',
  'ai_replies_month',
];
const form = reactive({});
const rows = ref([]);
const isLoading = ref(false);
const isSaving = ref(false);

const findRow = () => rows.value.find(row => row.name === SETTING && row.config_type === 'setting');
const settingValues = () => {
  const row = findRow();
  const config = row?.value ?? row?.default_value;
  return config?.value && typeof config.value === 'object' ? config.value : {};
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nHubConfigsAPI.get();
    rows.value = data || [];
    const values = settingValues();
    LIMIT_KEYS.forEach(key => {
      form[key] = values[key] === 0 || values[key] == null ? '' : values[key];
    });
  } catch {
    rows.value = [];
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const values = {};
    LIMIT_KEYS.forEach(key => {
      const number = Number(form[key]);
      if (Number.isFinite(number) && number > 0) values[key] = number;
    });
    const config = { name: SETTING, type: 'setting', value: values };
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

onMounted(load);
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
      <label
        v-for="key in LIMIT_KEYS"
        :key="key"
        class="flex flex-col gap-1 text-xs text-n-slate-11"
      >
        {{ t(`N8N_SETTINGS.LIMITS.KEYS.${key}`) }}
        <input
          v-model="form[key]"
          type="number"
          min="0"
          class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          placeholder="0"
        />
      </label>
    </div>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.LIMITS.UNLIMITED_HINT') }}
    </p>
  </div>
</template>
