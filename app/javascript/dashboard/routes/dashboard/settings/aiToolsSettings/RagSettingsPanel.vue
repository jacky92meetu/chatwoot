<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useCountdown } from 'dashboard/composables/useCountdown';
import { useEmitter } from 'dashboard/composables/emitter';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import {
  aiToolsRagImageSettingsAPI,
  aiToolsRagMediaSettingsAPI,
  aiToolsRagUploadSettingsAPI,
  aiToolsReindexCooldownAPI,
  aiToolsReindexScheduleAPI,
} from 'dashboard/api/aiToolsSettings';
import { AI_USAGE_CHANGED } from './usageEvents';
import AiUsagePanel from './AiUsagePanel.vue';
import Button from 'dashboard/components-next/button/Button.vue';

const { t } = useI18n();
const KILOBYTE = 1024;
const MEGABYTE = 1048576;

const image = ref({});
const modes = ref([]);
const media = ref({});
const maxImageKb = ref(0);
const minImageKb = ref(0);
const maxMediaKb = ref(0);
const uploadLimits = ref({});
const fileMb = ref(10);
const textMb = ref(2);
const schedule = ref('off');
const options = ref(['off', 'hourly', 'daily', 'weekly', 'monthly']);
const minutes = ref(5);
const maxRuns = ref(0);
const daily = ref({});
const isLoading = ref(false);
const isSavingImage = ref(false);
const isSavingUpload = ref(false);
const isSavingReindex = ref(false);

const dailySeconds = computed(() => daily.value.seconds_until_available || 0);

const apiError = error =>
  error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR');
const bytesToKb = bytes => Number(bytes || 0) / KILOBYTE;
const kbToBytes = kb => Math.round(Number(kb || 0) * KILOBYTE);

const applyImage = data => {
  image.value = data;
  maxImageKb.value = bytesToKb(data.max_image_bytes);
  minImageKb.value = bytesToKb(data.min_image_bytes);
};

const applyMedia = data => {
  media.value = data;
  maxMediaKb.value = bytesToKb(data.max_media_bytes);
};

const applyUpload = data => {
  const localUpload = data.local_upload || {};
  uploadLimits.value = data.limits || {};
  fileMb.value = Number(localUpload.max_file_bytes || 0) / MEGABYTE;
  textMb.value = Number(localUpload.max_text_bytes || 0) / MEGABYTE;
};

const applySchedule = data => {
  schedule.value = data.reindex_schedule;
  options.value = data.options;
};

const load = async ({ usageOnly = false } = {}) => {
  if (!usageOnly) isLoading.value = true;
  try {
    if (usageOnly) {
      const cooldownResponse = await aiToolsReindexCooldownAPI.getSettings();
      daily.value = cooldownResponse.data.reindex_daily || {};
      return;
    }
    const [
      imageResponse,
      mediaResponse,
      uploadResponse,
      scheduleResponse,
      cooldownResponse,
    ] = await Promise.all([
      aiToolsRagImageSettingsAPI.getSettings(),
      aiToolsRagMediaSettingsAPI.getSettings(),
      aiToolsRagUploadSettingsAPI.getSettings(),
      aiToolsReindexScheduleAPI.getSettings(),
      aiToolsReindexCooldownAPI.getSettings(),
    ]);
    applyImage(imageResponse.data.image);
    modes.value = imageResponse.data.modes;
    applyMedia(mediaResponse.data.media);
    applyUpload(uploadResponse.data);
    applySchedule(scheduleResponse.data);
    minutes.value = cooldownResponse.data.reindex_cooldown_minutes;
    maxRuns.value = cooldownResponse.data.reindex_max_runs_per_day;
    daily.value = cooldownResponse.data.reindex_daily || {};
  } catch (error) {
    if (!usageOnly) useAlert(apiError(error));
  } finally {
    if (!usageOnly) isLoading.value = false;
  }
};

const dailyCountdown = useCountdown(dailySeconds, () =>
  load({ usageOnly: true })
);

const saveImage = async () => {
  isSavingImage.value = true;
  try {
    const { data } = await aiToolsRagImageSettingsAPI.updateSettings({
      image: {
        ...image.value,
        max_image_bytes: kbToBytes(maxImageKb.value),
        min_image_bytes: kbToBytes(minImageKb.value),
      },
    });
    applyImage(data.image);
    modes.value = data.modes;
    useAlert(t('AI_TOOLS_SETTINGS.RAG_SETTINGS.IMAGE_SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSavingImage.value = false;
  }
};

const saveMedia = async () => {
  isSavingImage.value = true;
  try {
    const { data } = await aiToolsRagMediaSettingsAPI.updateSettings({
      media: {
        ...media.value,
        max_media_bytes: kbToBytes(maxMediaKb.value),
      },
    });
    applyMedia(data.media);
    useAlert(t('AI_TOOLS_SETTINGS.RAG_SETTINGS.MEDIA_SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSavingImage.value = false;
  }
};

const saveUpload = async () => {
  isSavingUpload.value = true;
  try {
    const { data } = await aiToolsRagUploadSettingsAPI.updateSettings({
      local_upload: {
        max_file_bytes: Math.round(Number(fileMb.value || 0) * MEGABYTE),
        max_text_bytes: Math.round(Number(textMb.value || 0) * MEGABYTE),
      },
    });
    applyUpload(data);
    useAlert(t('AI_TOOLS_SETTINGS.RAG_SETTINGS.UPLOAD_SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSavingUpload.value = false;
  }
};

const saveReindex = async () => {
  isSavingReindex.value = true;
  try {
    const [scheduleResponse, cooldownResponse] = await Promise.all([
      aiToolsReindexScheduleAPI.updateSettings({
        reindex_schedule: schedule.value,
      }),
      aiToolsReindexCooldownAPI.updateSettings({
        reindex_cooldown_minutes: minutes.value === '' ? 5 : minutes.value,
        reindex_max_runs_per_day: maxRuns.value === '' ? 0 : maxRuns.value,
      }),
    ]);
    applySchedule(scheduleResponse.data);
    minutes.value = cooldownResponse.data.reindex_cooldown_minutes;
    maxRuns.value = cooldownResponse.data.reindex_max_runs_per_day;
    daily.value = cooldownResponse.data.reindex_daily || {};
    useAlert(t('AI_TOOLS_SETTINGS.RAG_SETTINGS.REINDEX_SAVED'));
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSavingReindex.value = false;
  }
};

const refreshUsage = () => load({ usageOnly: true });
const { startRefetching } = useLiveRefresh(refreshUsage, 15000);
useEmitter(AI_USAGE_CHANGED, refreshUsage);

onMounted(() => {
  load();
  startRefetching();
});
</script>

<template>
  <div
    class="p-4 mb-4 border rounded-lg bg-n-alpha-1 border-n-slate-3"
    :class="{ 'opacity-60': isLoading }"
  >
    <h3 class="mb-1 text-sm font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.TITLE') }}
    </h3>
    <p class="mb-4 text-xs text-n-slate-11">
      {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.DESCRIPTION') }}
    </p>

    <AiUsagePanel feature="rag" />

    <section class="pb-4 mb-4 border-b border-n-weak">
      <h4 class="mb-2 text-xs font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.IMAGE_SECTION') }}
      </h4>
      <div class="flex flex-wrap items-end gap-3 mb-3">
        <label class="flex items-center gap-2 text-xs text-n-slate-11">
          <input v-model="image.enabled" type="checkbox" class="!mb-0" />
          {{ t('AI_TOOLS_SETTINGS.RAG_IMAGE.ENABLED') }}
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_IMAGE.MODE') }}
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
          <input
            v-model="image.include_alt_text"
            type="checkbox"
            class="!mb-0"
          />
          {{ t('AI_TOOLS_SETTINGS.RAG_IMAGE.INCLUDE_ALT') }}
        </label>
      </div>
      <div class="flex flex-wrap items-end gap-3 mb-3">
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_IMAGE.MAX_IMAGES') }}
          <input
            v-model.number="image.max_images_per_page"
            type="number"
            min="1"
            max="50"
            class="!mb-0 w-28"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_IMAGE.MAX_BYTES') }}
          <input
            v-model.number="maxImageKb"
            type="number"
            min="0.001"
            step="any"
            class="!mb-0 w-40"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_IMAGE.MIN_BYTES') }}
          <input
            v-model.number="minImageKb"
            type="number"
            min="0"
            step="any"
            class="!mb-0 w-28"
          />
        </label>
      </div>
      <label class="block mb-3 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RAG_IMAGE.PROMPT') }}
        <textarea
          v-model="image.prompt"
          rows="2"
          class="!mb-0 w-full"
          maxlength="2000"
        />
      </label>
      <Button
        sm
        :label="t('AI_TOOLS_SETTINGS.RAG_SETTINGS.SAVE_IMAGE')"
        :is-loading="isSavingImage"
        :disabled="isLoading"
        @click="saveImage"
      />
    </section>

    <section class="pb-4 mb-4 border-b border-n-weak">
      <h4 class="mb-2 text-xs font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.MEDIA_SECTION') }}
      </h4>
      <p class="mb-3 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.MEDIA_DESCRIPTION') }}
      </p>
      <div class="flex flex-wrap items-end gap-4 mb-3">
        <label class="flex items-center gap-2 text-xs text-n-slate-11">
          <input v-model="media.video_enabled" type="checkbox" class="!mb-0" />
          {{ t('AI_TOOLS_SETTINGS.RAG_MEDIA.VIDEO_ENABLED') }}
        </label>
        <label class="flex items-center gap-2 text-xs text-n-slate-11">
          <input v-model="media.audio_enabled" type="checkbox" class="!mb-0" />
          {{ t('AI_TOOLS_SETTINGS.RAG_MEDIA.AUDIO_ENABLED') }}
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_MEDIA.MAX_PER_PAGE') }}
          <input
            v-model.number="media.max_media_per_page"
            type="number"
            min="1"
            max="50"
            class="!mb-0 w-28"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_MEDIA.MAX_BYTES') }}
          <input
            v-model.number="maxMediaKb"
            type="number"
            min="1"
            step="any"
            class="!mb-0 w-40"
          />
        </label>
      </div>
      <label class="block mb-3 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RAG_MEDIA.PROMPT') }}
        <textarea
          v-model="media.prompt"
          rows="2"
          class="!mb-0 w-full"
          maxlength="2000"
        />
      </label>
      <Button
        sm
        :label="t('AI_TOOLS_SETTINGS.RAG_SETTINGS.SAVE_MEDIA')"
        :is-loading="isSavingImage"
        :disabled="isLoading"
        @click="saveMedia"
      />
    </section>

    <section class="pb-4 mb-4 border-b border-n-weak">
      <h4 class="mb-2 text-xs font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.UPLOAD_SECTION') }}
      </h4>
      <p class="mb-3 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.UPLOAD_DESCRIPTION') }}
      </p>
      <div class="flex flex-wrap items-end gap-3">
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.MAX_FILE_MB') }}
          <input
            v-model.number="fileMb"
            type="number"
            min="0.001"
            step="0.001"
            class="!mb-0 w-40"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.MAX_TEXT_MB') }}
          <input
            v-model.number="textMb"
            type="number"
            min="0.001"
            step="0.001"
            class="!mb-0 w-40"
          />
        </label>
        <Button
          sm
          :label="t('AI_TOOLS_SETTINGS.RAG_SETTINGS.SAVE_UPLOAD')"
          :is-loading="isSavingUpload"
          :disabled="isLoading"
          @click="saveUpload"
        />
      </div>
      <p
        v-if="uploadLimits.max_file_bytes"
        class="mt-2 mb-0 text-xs text-n-slate-11"
      >
        {{
          t('AI_TOOLS_SETTINGS.RAG_SETTINGS.UPLOAD_LIMITS_HINT', {
            file: uploadLimits.max_file_bytes[1] / MEGABYTE,
            text: uploadLimits.max_text_bytes[1] / MEGABYTE,
          })
        }}
      </p>
    </section>

    <section>
      <h4 class="mb-2 text-xs font-medium text-n-slate-12">
        {{ t('AI_TOOLS_SETTINGS.RAG_SETTINGS.REINDEX_SECTION') }}
      </h4>
      <div class="flex flex-wrap items-end gap-3">
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.REINDEX_SCHEDULE.FREQUENCY') }}
          <div class="relative">
            <select
              v-model="schedule"
              class="appearance-none bg-none w-48 pl-3 py-2 pr-9 !mb-0 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            >
              <option v-for="option in options" :key="option" :value="option">
                {{ t(`AI_TOOLS_SETTINGS.REINDEX_SCHEDULE.OPTIONS.${option}`) }}
              </option>
            </select>
            <span
              class="absolute inset-y-0 my-auto pointer-events-none right-3 i-lucide-chevron-down size-4 text-n-slate-11"
            />
          </div>
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.MINUTES') }}
          <input
            v-model.number="minutes"
            type="number"
            min="0"
            max="1440"
            step="1"
            class="!mb-0 w-40"
          />
        </label>
        <label class="text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.MAX_RUNS') }}
          <input
            v-model.number="maxRuns"
            type="number"
            min="0"
            max="1000"
            step="1"
            class="!mb-0 w-40"
          />
        </label>
        <Button
          sm
          :label="t('AI_TOOLS_SETTINGS.RAG_SETTINGS.SAVE_REINDEX')"
          :is-loading="isSavingReindex"
          :disabled="isLoading"
          @click="saveReindex"
        />
      </div>
      <p
        v-if="daily.limit > 0"
        class="mt-2 mb-0 text-xs"
        :class="daily.reached ? 'text-n-amber-11' : 'text-n-slate-11'"
      >
        {{
          t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.DAILY_USAGE', {
            used: daily.used || 0,
            limit: daily.limit,
          })
        }}
        <template v-if="daily.reached && dailyCountdown.active.value">
          {{
            t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.NEXT_REINDEX_IN', {
              time: dailyCountdown.text.value,
            })
          }}
        </template>
      </p>
      <p class="mt-2 mb-0 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.REINDEX_COOLDOWN.DESCRIPTION') }}
      </p>
    </section>
  </div>
</template>
