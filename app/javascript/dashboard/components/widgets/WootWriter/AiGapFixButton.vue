<script setup>
import { computed, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { vOnClickOutside } from '@vueuse/components';
import aiGapFixesAPI from 'dashboard/api/aiGapFixes';
import { notifyAiUsageChanged } from 'dashboard/routes/dashboard/settings/aiToolsSettings/usageEvents';
import NextButton from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
});
const { t } = useI18n();

const gaps = ref([]);
const canApprove = ref(false);
const aiEnabled = ref(true);
const isOpen = ref(false);
const savingId = ref(null);
const drafts = ref({});

const visible = computed(() => gaps.value.length > 0);

const load = async () => {
  try {
    const { data } = await aiGapFixesAPI.list(props.conversationId);
    aiEnabled.value = data.ai_enabled !== false;
    gaps.value = data.enabled || !aiEnabled.value ? data.gaps : [];
    canApprove.value = !!data.can_approve && aiEnabled.value;
    drafts.value = Object.fromEntries(
      gaps.value.map(gap => [gap.id, gap.faq_answer || ''])
    );
  } catch {
    gaps.value = [];
  }
};

const approve = async gap => {
  savingId.value = gap.id;
  try {
    await aiGapFixesAPI.approve(props.conversationId, gap.id, {
      question: gap.faq_question || gap.question,
      answer: drafts.value[gap.id],
    });
    useAlert(t('CONVERSATION.REPLYBOX.AI_GAP_FIX.APPROVED'));
    notifyAiUsageChanged();
    await load();
    if (!gaps.value.length) isOpen.value = false;
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('CONVERSATION.REPLYBOX.AI_GAP_FIX.ERROR')
    );
  } finally {
    savingId.value = null;
  }
};

watch(
  () => props.conversationId,
  () => {
    isOpen.value = false;
    load();
  }
);
onMounted(load);
</script>

<template>
  <div
    v-if="visible"
    v-on-click-outside="() => (isOpen = false)"
    class="relative"
  >
    <NextButton
      v-tooltip.top-end="
        aiEnabled
          ? t('CONVERSATION.REPLYBOX.AI_GAP_FIX.TOOLTIP')
          : t('CONVERSATION.REPLYBOX.AI_GAP_FIX.AI_DISABLED')
      "
      icon="i-ph-lightbulb"
      slate
      faded
      sm
      :disabled="!aiEnabled"
      @click="isOpen = !isOpen"
    />
    <div
      v-if="isOpen"
      class="absolute bottom-full start-0 z-50 mb-2 w-96 max-h-96 overflow-y-auto p-3 border rounded-lg shadow-lg bg-n-alpha-3 backdrop-blur-[100px] border-n-weak"
    >
      <p class="mb-2 text-xs text-n-slate-11">
        {{ t('CONVERSATION.REPLYBOX.AI_GAP_FIX.HELP') }}
      </p>
      <div
        v-for="gap in gaps"
        :key="gap.id"
        class="mb-3 pb-3 border-b last:mb-0 last:pb-0 last:border-0 border-n-weak"
      >
        <p class="mb-1 text-sm font-medium text-n-slate-12">
          {{ gap.faq_question || gap.question }}
        </p>
        <textarea
          v-if="canApprove"
          v-model="drafts[gap.id]"
          rows="4"
          class="w-full mb-2 text-sm"
        />
        <p v-else class="mb-2 text-sm whitespace-pre-wrap text-n-slate-12">
          {{ gap.faq_answer }}
        </p>
        <p v-if="gap.agent_evidence" class="mb-2 text-xs text-n-slate-11">
          {{ t('CONVERSATION.REPLYBOX.AI_GAP_FIX.FROM_AGENT') }}
        </p>
        <NextButton
          v-if="canApprove"
          sm
          :is-loading="savingId === gap.id"
          :disabled="!drafts[gap.id] || !aiEnabled"
          :label="t('CONVERSATION.REPLYBOX.AI_GAP_FIX.APPROVE')"
          @click="approve(gap)"
        />
      </div>
    </div>
  </div>
</template>
