<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsRateLimitSettingsAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const { t } = useI18n();
const enabled = ref(true);
const rpm = ref(120);
const concurrency = ref(10);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');

const apply = data => {
  const values = data.rate_limit || {};
  enabled.value = values.enabled !== false;
  rpm.value = values.requests_per_minute || 120;
  concurrency.value = values.max_concurrent || 10;
};

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsRateLimitSettingsAPI.getSettings();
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
    const { data } = await aiToolsRateLimitSettingsAPI.updateSettings({
      rate_limit: {
        enabled: enabled.value,
        requests_per_minute: rpm.value,
        max_concurrent: concurrency.value,
      },
    });
    apply(data);
    useAlert(t('AI_TOOLS_SETTINGS.RATE_LIMIT.SAVED'));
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
          {{ t('AI_TOOLS_SETTINGS.RATE_LIMIT.TITLE') }}
        </h3>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RATE_LIMIT.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('AI_TOOLS_SETTINGS.RATE_LIMIT.SAVE')"
        :is-loading="isSaving"
        :disabled="isLoading || isSaving"
        @click="save"
      />
    </div>
    <div class="flex items-center gap-2 mb-3 text-xs text-n-slate-11">
      <Switch v-model="enabled" />
      <span>{{ t('AI_TOOLS_SETTINGS.RATE_LIMIT.ENABLED') }}</span>
    </div>
    <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RATE_LIMIT.RPM') }}
        <input
          v-model.number="rpm"
          type="number"
          min="1"
          max="100000"
          class="!mb-0 w-full"
        />
      </label>
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RATE_LIMIT.CONCURRENCY') }}
        <input
          v-model.number="concurrency"
          type="number"
          min="1"
          max="10000"
          class="!mb-0 w-full"
        />
      </label>
    </div>
  </div>
</template>
