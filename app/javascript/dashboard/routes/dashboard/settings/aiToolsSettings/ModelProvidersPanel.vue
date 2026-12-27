<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsModelProvidersAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const ROLES = [
  'intent',
  'chat',
  'embedding',
  'contextual',
  'gap',
  'suggest',
  'deep',
  'rerank',
  'vision',
  'media',
];
const roles = ref({});
const engine = ref({
  topK: 6,
  rerankEnabled: false,
  rerankCandidates: 10,
  minScore: 0.6,
  minMargin: 0.02,
  queryExpansionEnabled: false,
  chunkSize: 1200,
  chunkOverlap: 200,
});
const options = ref({ providers: ['openrouter'], routing: ['default'] });
const DEFAULT_BASE_URLS = {
  openrouter: 'https://openrouter.ai/api/v1',
  openai: 'https://api.openai.com/v1',
};
const baseUrlPlaceholder = provider =>
  DEFAULT_BASE_URLS[provider] || 'https://...';
const saved = ref({ embeddingModel: '', provider: '', base_url: '' });
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const hydrate = data => {
  roles.value = Object.fromEntries(
    ROLES.map(role => [
      role,
      { ...data.roles[role], api_key: '', clear_key: false },
    ])
  );
  engine.value = {
    topK: data.engine.topK,
    rerankEnabled: !!data.engine.rerankEnabled,
    rerankCandidates: data.engine.rerankCandidates ?? 10,
    minScore: data.engine.minScore ?? 0.6,
    minMargin: data.engine.minMargin ?? 0.02,
    queryExpansionEnabled: !!data.engine.queryExpansionEnabled,
    chunkSize: data.engine.chunkSize ?? 1200,
    chunkOverlap: data.engine.chunkOverlap ?? 200,
  };
  options.value = { providers: data.providers, routing: data.routing };
  saved.value = {
    embeddingModel: data.roles.embedding.model,
    provider: data.roles.embedding.provider,
    base_url: data.roles.embedding.base_url,
  };
};

const embeddingChanged = computed(
  () =>
    !isLoading.value &&
    roles.value.embedding &&
    (roles.value.embedding.model !== saved.value.embeddingModel ||
      roles.value.embedding.provider !== saved.value.provider ||
      roles.value.embedding.base_url !== saved.value.base_url)
);

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsModelProvidersAPI.getSettings();
    hydrate(data);
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  // eslint-disable-next-line no-alert
  if (
    embeddingChanged.value &&
    !window.confirm(t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.CONFIRM_EMBEDDING'))
  ) {
    return;
  }
  isSaving.value = true;
  try {
    const { data } = await aiToolsModelProvidersAPI.updateSettings({
      roles: roles.value,
      engine: {
        topK: engine.value.topK,
        chatModel: roles.value.chat.model,
        embeddingModel: roles.value.embedding.model,
        rerankEnabled: engine.value.rerankEnabled,
        rerankCandidates: engine.value.rerankCandidates,
        minScore: engine.value.minScore,
        minMargin: engine.value.minMargin,
        queryExpansionEnabled: engine.value.queryExpansionEnabled,
        chunkSize: engine.value.chunkSize,
        chunkOverlap: engine.value.chunkOverlap,
      },
    });
    hydrate(data);
    if (data.reindex_required) {
      useAlert(t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.REINDEX_REQUIRED'));
    } else {
      useAlert(t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.SAVED'));
    }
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
      {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.DESCRIPTION') }}
    </p>
    <div
      v-for="role in ROLES"
      :key="role"
      class="flex flex-wrap items-end gap-3 mb-3"
    >
      <template v-if="roles[role]">
        <span class="w-44 pb-2 text-sm font-medium text-n-slate-12">
          {{ t(`AI_TOOLS_SETTINGS.MODEL_PROVIDERS.ROLES.${role}`) }}
        </span>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.PROVIDER') }}
          <div class="relative">
            <select
              v-model="roles[role].provider"
              class="w-44 pl-3 py-2 pr-9 !mb-0 text-sm appearance-none bg-none"
            >
              <option
                v-for="provider in options.providers"
                :key="provider"
                :value="provider"
              >
                {{ t(`AI_TOOLS_SETTINGS.MODEL_PROVIDERS.PROVIDERS.${provider}`) }}
              </option>
            </select>
            <span
              class="i-lucide-chevron-down absolute -translate-y-1/2 pointer-events-none size-4 top-1/2 ltr:right-3 rtl:left-3"
            />
          </div>
        </label>
        <label
          v-if="roles[role].provider === 'openrouter'"
          class="text-xs text-n-slate-11"
        >
          {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.ROUTING') }}
          <div class="relative">
            <select
              v-model="roles[role].routing"
              class="w-48 pl-3 py-2 pr-9 !mb-0 text-sm appearance-none bg-none"
            >
              <option
                v-for="routing in options.routing"
                :key="routing"
                :value="routing"
              >
                {{
                  t(`AI_TOOLS_SETTINGS.MODEL_PROVIDERS.ROUTING_OPTIONS.${routing}`)
                }}
              </option>
            </select>
            <span
              class="i-lucide-chevron-down absolute -translate-y-1/2 pointer-events-none size-4 top-1/2 ltr:right-3 rtl:left-3"
            />
          </div>
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.MODEL') }}
          <input
            v-model="roles[role].model"
            class="!mb-0 w-64"
            :placeholder="
              roles[role].default_model ||
              t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.MODEL_PLACEHOLDER')
            "
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.BASE_URL') }}
          <input
            v-model="roles[role].base_url"
            type="url"
            class="!mb-0 w-64"
            :placeholder="baseUrlPlaceholder(roles[role].provider)"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.API_KEY') }}
          <input
            v-model="roles[role].api_key"
            type="password"
            autocomplete="off"
            class="!mb-0 w-64"
            :placeholder="
              roles[role].has_key
                ? t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.KEY_SET')
                : t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.KEY_PLACEHOLDER')
            "
          />
        </label>
        <label
          v-if="roles[role].has_key"
          class="flex items-center gap-1 pb-2 text-xs text-n-slate-11"
        >
          <input
            v-model="roles[role].clear_key"
            type="checkbox"
            class="!mb-0"
          />
          {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.CLEAR_KEY') }}
        </label>
      </template>
    </div>
    <h4 class="mt-4 mb-2 text-xs font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.MODELS') }}
    </h4>
    <div class="flex flex-wrap items-end gap-3">
      <label class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.TOP_K') }}
        <input
          v-model.number="engine.topK"
          type="number"
          min="1"
          max="50"
          class="!mb-0 w-24"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        RAG chunk size (chars)
        <input
          v-model.number="engine.chunkSize"
          type="number"
          min="200"
          max="5000"
          class="!mb-0 w-28"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        RAG chunk overlap (chars)
        <input
          v-model.number="engine.chunkOverlap"
          type="number"
          min="0"
          class="!mb-0 w-28"
        />
      </label>
      <label class="flex items-center gap-2 pb-1 text-xs text-n-slate-11">
        <input v-model="engine.rerankEnabled" type="checkbox" class="!mb-0" />
        RAG rerank retrieval chunks
      </label>
      <label class="text-xs text-n-slate-11">
        RAG rerank candidates
        <input
          v-model.number="engine.rerankCandidates"
          type="number"
          min="2"
          max="30"
          class="!mb-0 w-20"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        RAG min score (0-1)
        <input
          v-model.number="engine.minScore"
          type="number"
          min="0"
          max="1"
          step="0.01"
          class="!mb-0 w-20"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        RAG min margin (0-1)
        <input
          v-model.number="engine.minMargin"
          type="number"
          min="0"
          max="1"
          step="0.01"
          class="!mb-0 w-20"
        />
      </label>
      <label class="flex items-center gap-2 pb-1 text-xs text-n-slate-11">
        <input
          v-model="engine.queryExpansionEnabled"
          type="checkbox"
          class="!mb-0"
        />
        RAG query expansion after NO_ANSWER
      </label>
      <Button
        sm
        :label="t('AI_TOOLS_SETTINGS.MODEL_PROVIDERS.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
    </div>
  </div>
</template>
