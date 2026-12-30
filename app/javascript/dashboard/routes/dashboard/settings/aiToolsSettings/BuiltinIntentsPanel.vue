<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsBuiltinIntentSettingsAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();
const intents = ref([]);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  intents.value = (data.intents || []).map(intent => ({
    ...intent,
    keywordsText: (intent.keywords || []).join('\n'),
  }));
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsBuiltinIntentSettingsAPI.getSettings();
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
    const { data } = await aiToolsBuiltinIntentSettingsAPI.updateSettings({
      intents: intents.value.map(intent => ({
        name: intent.name,
        description: intent.description,
        keywords: intent.keywordsText
          .split('\n')
          .map(keyword => keyword.trim())
          .filter(Boolean),
        directMessage: intent.directMessage,
        is_active: intent.is_active,
      })),
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.SAVED'));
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
          {{ t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.TITLE') }}
        </h3>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading || isSaving"
        @click="save"
      />
    </div>
    <div class="grid grid-cols-1 gap-4">
      <div
        v-for="intent in intents"
        :key="intent.name"
        class="p-3 border rounded-lg border-n-slate-3 bg-n-alpha-black1"
      >
        <div class="flex items-center justify-between gap-3 mb-2">
          <code class="text-xs font-medium text-n-slate-12">{{
            intent.name
          }}</code>
          <div class="flex items-center gap-2 text-xs text-n-slate-11">
            <Switch v-model="intent.is_active" />
            <span>{{ t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.ACTIVE') }}</span>
          </div>
        </div>
        <label class="flex flex-col gap-1 mb-2 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.DESCRIPTION_LABEL') }}
          <textarea
            v-model="intent.description"
            rows="2"
            maxlength="2000"
            class="!mb-0 w-full"
          />
        </label>
        <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
          <label class="flex flex-col gap-1 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.KEYWORDS') }}
            <textarea
              v-model="intent.keywordsText"
              rows="4"
              class="!mb-0 w-full"
            />
          </label>
          <label class="flex flex-col gap-1 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.BUILTIN_INTENTS.DIRECT_MESSAGE') }}
            <input
              v-model="intent.directMessage"
              type="text"
              maxlength="120"
              class="!mb-0 w-full"
            />
          </label>
        </div>
      </div>
    </div>
  </div>
</template>
