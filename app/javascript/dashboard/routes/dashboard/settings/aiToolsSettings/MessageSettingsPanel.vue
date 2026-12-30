<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsMessageSettingsAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();
const messages = ref([]);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsMessageSettingsAPI.getSettings();
    messages.value = data.messages || [];
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await aiToolsMessageSettingsAPI.updateSettings({
      messages: messages.value.map(message => ({
        name: message.name,
        intent: message.intent,
        fallback: message.fallback,
        is_active: message.is_active,
      })),
    });
    messages.value = data.messages || messages.value;
    useAlert(t('AI_TOOLS_SETTINGS.MESSAGE_SETTINGS.SAVED'));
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
    <div class="flex flex-wrap items-start justify-between gap-3 mb-3">
      <div>
        <h3 class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.MESSAGE_SETTINGS.TITLE') }}
        </h3>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.MESSAGE_SETTINGS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('AI_TOOLS_SETTINGS.MESSAGE_SETTINGS.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading || isSaving"
        @click="save"
      />
    </div>
    <div class="grid grid-cols-1 gap-4">
      <div
        v-for="message in messages"
        :key="message.name"
        class="p-3 border rounded-lg border-n-slate-3 bg-n-alpha-black1"
      >
        <div class="flex items-center justify-between gap-3 mb-2">
          <code class="text-xs font-medium text-n-slate-12">{{
            message.name
          }}</code>
          <div class="flex items-center gap-2 text-xs text-n-slate-11">
            <Switch v-model="message.is_active" />
            <span>{{ t('AI_TOOLS_SETTINGS.MESSAGE_SETTINGS.ACTIVE') }}</span>
          </div>
        </div>
        <label class="flex flex-col gap-1 mb-2 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.MESSAGE_SETTINGS.INTENT') }}
          <textarea
            v-model="message.intent"
            rows="2"
            maxlength="2000"
            class="!mb-0 w-full"
          />
        </label>
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.MESSAGE_SETTINGS.FALLBACK') }}
          <textarea
            v-model="message.fallback"
            rows="2"
            maxlength="4000"
            class="!mb-0 w-full"
          />
        </label>
      </div>
    </div>
  </div>
</template>
