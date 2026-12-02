<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import { n8nHubConfigsAPI } from 'dashboard/api/n8nSettings';

const emit = defineEmits(['saved']);
const { t } = useI18n();

const KEY_NAME = 'openrouterApiKey';
const URL_NAME = 'openrouterBaseUrl';

const apiKey = ref('');
const baseUrl = ref('');
const rows = ref([]);
const isLoading = ref(false);
const isSaving = ref(false);

const findRow = name =>
  rows.value.find(row => row.config_type === 'setting' && row.name === name) ||
  null;

const settingValue = row => {
  const config = row?.value ?? row?.default_value;
  return config && typeof config === 'object' ? config.value ?? '' : '';
};

const load = async () => {
  isLoading.value = true;
  try {
    const response = await n8nHubConfigsAPI.get();
    rows.value = response.data || [];
    baseUrl.value = settingValue(findRow(URL_NAME));
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        error?.response?.data?.message ||
        t('N8N_SETTINGS.API.ERROR')
    );
  } finally {
    isLoading.value = false;
  }
};

const upsert = async (name, description, value) => {
  const existing = findRow(name);
  const config = { name, type: 'setting', value };
  const body = {
    name,
    config_type: 'setting',
    description,
    value: config,
    default_value: config,
    is_active: true,
  };

  if (existing) {
    await n8nHubConfigsAPI.update(existing.id, { n8n_hub_config: body });
  } else {
    await n8nHubConfigsAPI.create({ n8n_hub_config: body });
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    if (apiKey.value.trim()) {
      await upsert(
        KEY_NAME,
        'Per-account OpenRouter API key (BYOK)',
        apiKey.value.trim()
      );
    }
    if (baseUrl.value.trim()) {
      await upsert(
        URL_NAME,
        'Per-account OpenRouter base URL',
        baseUrl.value.trim()
      );
    }
    apiKey.value = '';
    await load();
    useAlert(t('N8N_SETTINGS.OPENROUTER.SAVED'));
    emit('saved');
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        error?.response?.data?.message ||
        t('N8N_SETTINGS.API.ERROR')
    );
  } finally {
    isSaving.value = false;
  }
};

const clear = async () => {
  isSaving.value = true;
  try {
    const keyRow = findRow(KEY_NAME);
    const urlRow = findRow(URL_NAME);
    if (keyRow) {
      await upsert(
        KEY_NAME,
        'Per-account OpenRouter API key (BYOK)',
        ''
      );
    }
    if (urlRow) {
      await upsert(URL_NAME, 'Per-account OpenRouter base URL', '');
    }
    apiKey.value = '';
    baseUrl.value = '';
    await load();
    useAlert(t('N8N_SETTINGS.OPENROUTER.CLEARED'));
    emit('saved');
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        error?.response?.data?.message ||
        t('N8N_SETTINGS.API.ERROR')
    );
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
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <p class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('N8N_SETTINGS.OPENROUTER.TITLE') }}
        </p>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.OPENROUTER.DESCRIPTION') }}
        </p>
      </div>
      <span class="text-xs text-n-slate-11">
        {{
          settingValue(findRow(KEY_NAME))
            ? t('N8N_SETTINGS.OPENROUTER.CONFIGURED')
            : t('N8N_SETTINGS.OPENROUTER.SERVER_DEFAULT')
        }}
      </span>
    </div>

    <div class="grid grid-cols-1 gap-3 mt-3 md:grid-cols-2">
      <Input
        v-model="apiKey"
        type="password"
        :label="t('N8N_SETTINGS.OPENROUTER.API_KEY')"
        :placeholder="
          findRow(KEY_NAME)
            ? t('N8N_SETTINGS.OPENROUTER.PLACEHOLDER')
            : 'sk-or-v1-...'
        "
        :message="t('N8N_SETTINGS.OPENROUTER.API_KEY_HINT')"
        message-type="info"
        :disabled="isSaving"
      />
      <Input
        v-model="baseUrl"
        type="text"
        :label="t('N8N_SETTINGS.OPENROUTER.BASE_URL')"
        placeholder="https://openrouter.ai/api/v1"
        :message="t('N8N_SETTINGS.OPENROUTER.BASE_URL_HINT')"
        message-type="info"
        :disabled="isSaving"
      />
    </div>

    <div class="flex justify-end gap-2 mt-3">
      <Button
        faded
        slate
        size="sm"
        :label="t('N8N_SETTINGS.OPENROUTER.CLEAR')"
        :is-loading="isSaving"
        :disabled="isSaving || (!findRow(KEY_NAME) && !findRow(URL_NAME))"
        @click="clear"
      />
      <Button
        size="sm"
        :label="t('N8N_SETTINGS.OPENROUTER.SAVE')"
        :is-loading="isSaving"
        :disabled="isSaving || (!apiKey.trim() && !baseUrl.trim())"
        @click="save"
      />
    </div>
  </div>
</template>
