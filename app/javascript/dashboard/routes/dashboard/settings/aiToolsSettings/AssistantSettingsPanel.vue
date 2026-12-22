<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsAiAssistantAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const showName = ref('');
const globalPrompt = ref('');
const ragRules = ref('');
const defaultPrompt = ref('');
const defaultRagRules = ref('');
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  showName.value = data.show_name || '';
  globalPrompt.value = data.global_system_prompt || '';
  ragRules.value = data.rag_answer_rules || '';
  defaultPrompt.value = data.default_prompt || '';
  defaultRagRules.value = data.default_rag_answer_rules || '';
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsAiAssistantAPI.getSettings();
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
    const { data } = await aiToolsAiAssistantAPI.updateSettings({
      show_name: showName.value,
      global_system_prompt: globalPrompt.value,
      rag_answer_rules: ragRules.value,
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.SAVED'));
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
          {{ t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.TITLE') }}
        </h3>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading || isSaving"
        @click="save"
      />
    </div>
    <label class="flex flex-col gap-1 mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.SHOW_NAME') }}
      <input
        v-model="showName"
        type="text"
        maxlength="80"
        class="!mb-0 w-full max-w-md"
        :placeholder="t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.SHOW_NAME_PLACEHOLDER')"
      />
    </label>
    <label class="flex flex-col gap-1 mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.GLOBAL_PROMPT') }}
      <textarea
        v-model="globalPrompt"
        rows="5"
        maxlength="8000"
        class="!mb-0 w-full"
        :placeholder="defaultPrompt"
      />
    </label>
    <label class="flex flex-col gap-1 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.ASSISTANT_SETTINGS.RAG_RULES') }}
      <textarea
        v-model="ragRules"
        rows="5"
        maxlength="8000"
        class="!mb-0 w-full"
        :placeholder="defaultRagRules"
      />
    </label>
  </div>
</template>