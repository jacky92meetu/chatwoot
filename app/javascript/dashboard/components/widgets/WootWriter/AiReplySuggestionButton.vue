<script setup>
import { computed, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useEmitter } from 'dashboard/composables/emitter';
import { vOnClickOutside } from '@vueuse/components';
import aiReplySuggestionAPI from 'dashboard/api/aiReplySuggestion';
import {
  AI_USAGE_CHANGED,
  notifyAiUsageChanged,
} from 'dashboard/routes/dashboard/settings/aiToolsSettings/usageEvents';
import NextButton from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
});
const emit = defineEmits(['use']);
const { t } = useI18n();

const status = ref(null);
const suggestion = ref('');
const extraContext = ref('');
const isOpen = ref(false);
const isLoading = ref(false);

const daily = computed(() => status.value?.reply_suggestion_daily || {});
const charge = computed(
  () => Number(status.value?.reply_suggestion_charge) || 0
);
const limitReached = computed(() => !!daily.value.reached);
const aiDisabled = computed(() => status.value?.ai_enabled === false);
const visible = computed(
  () =>
    status.value?.configured === true ||
    (status.value?.available === true && status.value?.configured !== false)
);
const disabled = computed(() => aiDisabled.value || limitReached.value);
const remaining = computed(() =>
  Math.max((daily.value.limit || 0) - (daily.value.used || 0), 0)
);

const loadStatus = async () => {
  try {
    const { data } = await aiReplySuggestionAPI.getStatus(props.conversationId);
    status.value = data;
  } catch {
    status.value = null;
  }
};

const generate = async () => {
  isLoading.value = true;
  isOpen.value = true;
  try {
    const { data } = await aiReplySuggestionAPI.generate(
      props.conversationId,
      extraContext.value.trim()
    );
    suggestion.value = data.suggestion;
    status.value = { ...status.value, reply_suggestion_daily: data.daily };
    notifyAiUsageChanged();
  } catch (error) {
    suggestion.value = '';
    isOpen.value = false;
    useAlert(
      error?.response?.data?.error ||
        t('CONVERSATION.REPLYBOX.AI_SUGGESTION.ERROR')
    );
    loadStatus();
  } finally {
    isLoading.value = false;
  }
};

const onButtonClick = () => {
  if (isLoading.value || disabled.value) return;
  isOpen.value = !isOpen.value;
};

const useSuggestion = () => {
  emit('use', suggestion.value);
  isOpen.value = false;
};

watch(
  () => props.conversationId,
  () => {
    suggestion.value = '';
    extraContext.value = '';
    isOpen.value = false;
    loadStatus();
  }
);
useEmitter(AI_USAGE_CHANGED, loadStatus);
onMounted(loadStatus);
</script>

<template>
  <div
    v-if="visible"
    v-on-click-outside="() => (isOpen = false)"
    class="relative"
  >
    <NextButton
      v-tooltip.top-end="
        aiDisabled
          ? t('CONVERSATION.REPLYBOX.AI_SUGGESTION.AI_DISABLED')
          : limitReached
            ? t('CONVERSATION.REPLYBOX.AI_SUGGESTION.LIMIT_REACHED')
            : t('CONVERSATION.REPLYBOX.AI_SUGGESTION.TOOLTIP')
      "
      icon="i-ph-magic-wand"
      slate
      faded
      sm
      :is-loading="isLoading"
      :disabled="disabled"
      @click="onButtonClick"
    />
    <div
      v-if="isOpen"
      class="absolute bottom-full start-0 z-50 w-96 max-w-[calc(100vw-2rem)] max-h-[70vh] p-3 mb-2 overflow-y-auto border rounded-lg shadow-lg bg-n-alpha-3 backdrop-blur-[100px] border-n-weak"
    >
      <p v-if="isLoading" class="mb-0 text-sm text-n-slate-11">
        {{ t('CONVERSATION.REPLYBOX.AI_SUGGESTION.GENERATING') }}
      </p>
      <template v-else>
        <p
          v-if="suggestion"
          class="mb-2 text-sm whitespace-pre-wrap text-n-slate-12"
        >
          {{ suggestion }}
        </p>
        <textarea
          v-model="extraContext"
          rows="2"
          class="w-full p-2 text-sm text-n-slate-12 rounded-lg resize-y outline outline-1 outline-n-weak bg-n-alpha-black2"
          :placeholder="
            t('CONVERSATION.REPLYBOX.AI_SUGGESTION.EXTRA_PLACEHOLDER')
          "
        />
        <div class="flex flex-col gap-2 mt-2">
          <span class="text-xs text-n-slate-11">
            <template v-if="daily.limit > 0">
              {{
                t('CONVERSATION.REPLYBOX.AI_SUGGESTION.REMAINING', {
                  remaining,
                  limit: daily.limit,
                })
              }}
            </template>
            <template v-if="charge > 0">
              {{
                t('CONVERSATION.REPLYBOX.AI_SUGGESTION.CREDITS', {
                  count: charge,
                })
              }}
            </template>
          </span>
          <div class="flex justify-end gap-2">
            <NextButton
              sm
              slate
              faded
              :disabled="disabled"
              :label="
                suggestion
                  ? t('CONVERSATION.REPLYBOX.AI_SUGGESTION.REGENERATE')
                  : t('CONVERSATION.REPLYBOX.AI_SUGGESTION.GENERATE')
              "
              @click="generate"
            />
            <NextButton
              v-if="suggestion"
              sm
              :label="t('CONVERSATION.REPLYBOX.AI_SUGGESTION.USE')"
              @click="useSuggestion"
            />
          </div>
        </div>
      </template>
    </div>
  </div>
</template>
