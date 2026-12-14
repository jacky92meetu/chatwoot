<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import { n8nOpenRouterSettingsAPI } from 'dashboard/api/n8nSettings';

const emit = defineEmits(['saved']);
const { t } = useI18n();

const apiKey = ref('');
const baseUrl = ref('');
const configured = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error ||
  error?.response?.data?.message ||
  t('N8N_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nOpenRouterSettingsAPI.getSettings();
    configured.value = !!data.api_key_configured;
    baseUrl.value = data.base_url || '';
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    await n8nOpenRouterSettingsAPI.updateSettings({
      api_key: apiKey.value.trim(),
      base_url: baseUrl.value.trim(),
    });
    apiKey.value = '';
    await load();
    useAlert(t('N8N_SETTINGS.OPENROUTER.SAVED'));
    emit('saved');
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

const clear = async () => {
  isSaving.value = true;
  try {
    await n8nOpenRouterSettingsAPI.updateSettings({ clear: true });
    apiKey.value = '';
    baseUrl.value = '';
    await load();
    useAlert(t('N8N_SETTINGS.OPENROUTER.CLEARED'));
    emit('saved');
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
          configured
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
          configured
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
        :disabled="isSaving || (!configured && !baseUrl.trim())"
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
