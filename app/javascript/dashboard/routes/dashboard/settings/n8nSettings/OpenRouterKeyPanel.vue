<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import { n8nHubGlobalVarsAPI } from 'dashboard/api/n8nSettings';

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
  rows.value.find(row => row.name === name) || null;

const load = async () => {
  isLoading.value = true;
  try {
    const response = await n8nHubGlobalVarsAPI.get();
    rows.value = response.data || [];
    baseUrl.value = findRow(URL_NAME)?.value || '';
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

const upsert = async (name, description, value, isSecret) => {
  const existing = findRow(name);
  const body = { name, description, value, is_secret: isSecret, is_active: true };

  if (existing) {
    await n8nHubGlobalVarsAPI.update(existing.id, {
      n8n_hub_global_var: body,
    });
  } else {
    await n8nHubGlobalVarsAPI.create({ n8n_hub_global_var: body });
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    if (apiKey.value.trim()) {
      await upsert(
        KEY_NAME,
        'Per-account OpenRouter API key (BYOK)',
        apiKey.value.trim(),
        true
      );
    }
    if (baseUrl.value.trim()) {
      await upsert(
        URL_NAME,
        'Per-account OpenRouter base URL',
        baseUrl.value.trim(),
        false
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
    if (keyRow) await n8nHubGlobalVarsAPI.delete(keyRow.id);
    if (urlRow) await n8nHubGlobalVarsAPI.delete(urlRow.id);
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
          findRow(KEY_NAME)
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
        :disabled="isSaving || !apiKey.trim()"
        @click="save"
      />
    </div>
  </div>
</template>
