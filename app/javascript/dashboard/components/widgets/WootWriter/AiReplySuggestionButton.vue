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
} from 'dashboard/routes/dashboard/settings/n8nSettings/usageEvents';
import NextButton from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
});
const emit = defineEmits(['use']);
const { t } = useI18n();

const status = ref(null);
const suggestion = ref('');
const isOpen = ref(false);
const isLoading = ref(false);

const daily = computed(() => status.value?.reply_suggestion_daily || {});
const charge = computed(
  () => Number(status.value?.reply_suggestion_charge) || 0
);
const limitReached = computed(() => !!daily.value.reached);
const visible = computed(() => !!status.value?.available);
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
    const { data } = await aiReplySuggestionAPI.generate(props.conversationId);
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
  if (isLoading.value) return;
  generate();
};

const useSuggestion = () => {
  emit('use', suggestion.value);
  isOpen.value = false;
};

watch(
  () => props.conversationId,
  () => {
    suggestion.value = '';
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
        limitReached
          ? t('CONVERSATION.REPLYBOX.AI_SUGGESTION.LIMIT_REACHED')
          : t('CONVERSATION.REPLYBOX.AI_SUGGESTION.TOOLTIP')
      "
      icon="i-ph-magic-wand"
      slate
      faded
      sm
      :is-loading="isLoading"
      :disabled="limitReached"
      @click="onButtonClick"
    />
    <div
      v-if="isOpen"
      class="absolute bottom-full start-0 z-50 mb-2 w-80 p-3 border rounded-lg shadow-lg bg-n-alpha-3 backdrop-blur-[100px] border-n-weak"
    >
      <p v-if="isLoading" class="mb-0 text-sm text-n-slate-11">
        {{ t('CONVERSATION.REPLYBOX.AI_SUGGESTION.GENERATING') }}
      </p>
      <template v-else>
        <p class="mb-2 text-sm whitespace-pre-wrap text-n-slate-12">
          {{ suggestion }}
        </p>
        <div class="flex items-center justify-between gap-2">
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
          <div class="flex gap-2">
            <NextButton
              sm
              slate
              faded
              :disabled="limitReached"
              :label="t('CONVERSATION.REPLYBOX.AI_SUGGESTION.REGENERATE')"
              @click="generate"
            />
            <NextButton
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
