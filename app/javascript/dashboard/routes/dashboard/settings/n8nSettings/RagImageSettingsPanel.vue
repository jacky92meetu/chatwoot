<script setup>
import { onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nRagImageSettingsAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();

const image = ref({});
const modes = ref([]);
const isLoading = ref(false);
const isSaving = ref(false);

const apiError = error =>
  error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nRagImageSettingsAPI.getSettings();
    image.value = data.image;
    modes.value = data.modes;
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    const { data } = await n8nRagImageSettingsAPI.updateSettings({
      image: image.value,
    });
    image.value = data.image;
    modes.value = data.modes;
    useAlert(t('N8N_SETTINGS.RAG_IMAGE.SAVED'));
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
      {{ t('N8N_SETTINGS.RAG_IMAGE.TITLE') }}
    </h3>
    <p class="mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.RAG_IMAGE.DESCRIPTION') }}
    </p>
    <div class="flex flex-wrap items-end gap-3 mb-3">
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        <input v-model="image.enabled" type="checkbox" class="!mb-0" />
        {{ t('N8N_SETTINGS.RAG_IMAGE.ENABLED') }}
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.RAG_IMAGE.MODE') }}
        <div class="relative">
          <select
            v-model="image.mode"
            class="pl-3 py-2 pr-9 !mb-0 text-sm appearance-none bg-none"
          >
            <option v-for="mode in modes" :key="mode" :value="mode">
              {{ mode }}
            </option>
          </select>
          <span
            class="i-lucide-chevron-down absolute -translate-y-1/2 pointer-events-none size-4 top-1/2 ltr:right-3 rtl:left-3"
          />
        </div>
      </label>
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        <input v-model="image.include_alt_text" type="checkbox" class="!mb-0" />
        {{ t('N8N_SETTINGS.RAG_IMAGE.INCLUDE_ALT') }}
      </label>
    </div>
    <div class="flex flex-wrap items-end gap-3 mb-3">
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.RAG_IMAGE.MAX_IMAGES') }}
        <input
          v-model.number="image.max_images_per_page"
          type="number"
          min="1"
          max="50"
          class="!mb-0 w-28"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.RAG_IMAGE.MAX_BYTES') }}
        <input
          v-model.number="image.max_image_bytes"
          type="number"
          min="1"
          class="!mb-0 w-40"
        />
      </label>
      <label class="text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.RAG_IMAGE.MIN_BYTES') }}
        <input
          v-model.number="image.min_image_bytes"
          type="number"
          min="0"
          class="!mb-0 w-28"
        />
      </label>
    </div>
    <label class="block mb-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.RAG_IMAGE.PROMPT') }}
      <textarea
        v-model="image.prompt"
        rows="2"
        class="!mb-0 w-full"
        maxlength="2000"
      />
    </label>
    <Button
      sm
      :label="t('N8N_SETTINGS.RAG_IMAGE.SAVE')"
      :is-loading="isSaving"
      :disabled="isLoading"
      @click="save"
    />
  </div>
</template>
