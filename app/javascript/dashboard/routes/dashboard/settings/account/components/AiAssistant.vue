<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import NextButton from 'dashboard/components-next/button/Button.vue';
import NextInput from 'next/input/Input.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import { n8nAiAssistantAPI } from 'dashboard/api/n8nSettings';
import SectionLayout from './SectionLayout.vue';

const { t } = useI18n();
const showName = ref('');
const globalPrompt = ref('');
const ragRules = ref('');
const defaultPrompt = ref('');
const defaultRagRules = ref('');
const isLoading = ref(false);
const isSaving = ref(false);

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nAiAssistantAPI.getSettings();
    showName.value = data.show_name || '';
    globalPrompt.value = data.global_system_prompt || '';
    ragRules.value = data.rag_answer_rules || '';
    defaultPrompt.value = data.default_prompt || '';
    defaultRagRules.value = data.default_rag_answer_rules || '';
  } catch {
    useAlert(t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.LOAD_ERROR'));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nAiAssistantAPI.updateSettings({
      show_name: showName.value,
      global_system_prompt: globalPrompt.value,
      rag_answer_rules: ragRules.value,
    });
    showName.value = data.show_name || '';
    globalPrompt.value = data.global_system_prompt || '';
    ragRules.value = data.rag_answer_rules || '';
    useAlert(t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.SUCCESS'));
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.ERROR')
    );
  } finally {
    isSaving.value = false;
  }
};

onMounted(load);
</script>

<template>
  <SectionLayout
    :title="t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.TITLE')"
    :description="t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.NOTE')"
    with-border
  >
    <div class="grid gap-4">
      <label class="flex flex-col gap-1 text-sm">
        {{ t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.SHOW_NAME') }}
        <NextInput
          v-model="showName"
          type="text"
          class="w-full"
          :placeholder="
            t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.SHOW_NAME_PLACEHOLDER')
          "
        />
      </label>
      <label class="flex flex-col gap-1 text-sm">
        {{ t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.GLOBAL_PROMPT') }}
        <TextArea
          v-model="globalPrompt"
          :placeholder="defaultPrompt"
          :max-length="8000"
          class="w-full"
        />
      </label>
      <label class="flex flex-col gap-1 text-sm">
        {{ t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.RAG_RULES') }}
        <TextArea
          v-model="ragRules"
          :placeholder="defaultRagRules"
          :max-length="8000"
          class="w-full"
        />
      </label>
      <div>
        <NextButton
          blue
          :is-loading="isSaving"
          :disabled="isLoading"
          @click="save"
        >
          {{ t('GENERAL_SETTINGS.FORM.AI_ASSISTANT.SAVE') }}
        </NextButton>
      </div>
    </div>
  </SectionLayout>
</template>
