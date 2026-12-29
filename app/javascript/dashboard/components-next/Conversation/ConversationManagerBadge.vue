<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  conversation: {
    type: Object,
    required: true,
  },
  inbox: {
    type: Object,
    default: () => ({}),
  },
  compact: {
    type: Boolean,
    default: false,
  },
});

const { t } = useI18n();

const AI_ASSIGNEE_TYPES = ['AgentBot', 'Captain::Assistant'];

const meta = computed(() => props.conversation?.meta || {});
const assignee = computed(() => meta.value.assignee || {});
const isAiAssignee = computed(() =>
  AI_ASSIGNEE_TYPES.includes(meta.value.assignee_type)
);
const isAiManaged = computed(
  () =>
    isAiAssignee.value ||
    (props.conversation?.status === 'pending' &&
      !assignee.value.id &&
      props.inbox?.ai_available === true &&
      props.inbox?.ai_enabled !== false)
);

const badge = computed(() => {
  if (isAiManaged.value) {
    return {
      key: 'ai',
      icon: 'i-lucide-bot',
      label: t('CONVERSATION.MANAGER.AI'),
      tooltip: t('CONVERSATION.MANAGER.AI_HINT'),
      class: 'bg-n-violet-3 text-n-violet-11',
    };
  }
  return {
    key: 'human',
    icon: 'i-lucide-user-round',
    label: t('CONVERSATION.MANAGER.HUMAN'),
    tooltip: assignee.value.name
      ? t('CONVERSATION.MANAGER.HUMAN_NAMED', { name: assignee.value.name })
      : t('CONVERSATION.MANAGER.HUMAN_HINT'),
    class: 'bg-n-slate-3 text-n-slate-11',
  };
});
</script>

<template>
  <span
    v-tooltip.top="badge.tooltip"
    class="inline-flex items-center gap-1 font-medium rounded-md whitespace-nowrap"
    :class="[badge.class, compact ? 'p-1' : 'px-2 py-0.5 text-xs']"
  >
    <Icon :icon="badge.icon" :class="compact ? 'size-3.5' : 'size-3'" />
    <span v-if="!compact">{{ badge.label }}</span>
  </span>
</template>
