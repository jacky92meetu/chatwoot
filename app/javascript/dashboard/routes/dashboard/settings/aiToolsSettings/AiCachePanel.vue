<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsAiCacheAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();

const enabled = ref(true);
const expiryHours = ref(168);
const entries = ref(0);
const sizeBytes = ref(0);
const isLoading = ref(false);
const isSaving = ref(false);
const isClearing = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  enabled.value = data.cache_enabled !== false;
  expiryHours.value = data.cache_expiry_hours;
  entries.value = data.entries || 0;
  sizeBytes.value = data.size_bytes || 0;
};

const formatSize = bytes => {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsAiCacheAPI.getSettings();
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
    const { data } = await aiToolsAiCacheAPI.updateSettings({
      cache_enabled: enabled.value,
      cache_expiry_hours: expiryHours.value,
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.AI_CACHE.SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

const clearCache = async () => {
  // eslint-disable-next-line no-alert
  if (!window.confirm(t('AI_TOOLS_SETTINGS.AI_CACHE.CLEAR_CONFIRM'))) return;
  isClearing.value = true;
  try {
    const { data } = await aiToolsAiCacheAPI.clear();
    apply(data);
    useAlert(
      t('AI_TOOLS_SETTINGS.AI_CACHE.CLEARED', { count: data.cleared || 0 })
    );
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isClearing.value = false;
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
      {{ t('AI_TOOLS_SETTINGS.AI_CACHE.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.AI_CACHE.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-4">
      <div class="flex items-center gap-2 text-sm text-n-slate-12">
        <Switch v-model="enabled" />
        <span>{{ t('AI_TOOLS_SETTINGS.AI_CACHE.ENABLED') }}</span>
      </div>
      <label class="text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.AI_CACHE.EXPIRY_HOURS') }}
        <input
          v-model.number="expiryHours"
          type="number"
          min="1"
          max="8760"
          step="1"
          class="!mb-0 w-32"
        />
      </label>
      <Button
        sm
        :label="t('AI_TOOLS_SETTINGS.AI_CACHE.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading"
        @click="save"
      />
      <Button
        sm
        ruby
        faded
        icon="i-lucide-trash-2"
        :label="t('AI_TOOLS_SETTINGS.AI_CACHE.CLEAR')"
        :is-loading="isClearing"
        :disabled="isLoading || !entries"
        @click="clearCache"
      />
    </div>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{
        t('AI_TOOLS_SETTINGS.AI_CACHE.ENTRIES', {
          count: entries,
          size: formatSize(sizeBytes),
        })
      }}
    </p>
  </div>
</template>
