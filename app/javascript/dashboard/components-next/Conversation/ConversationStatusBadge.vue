<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { CONVERSATION_STATUS } from 'shared/constants/messages';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  status: {
    type: String,
    default: '',
  },
  compact: {
    type: Boolean,
    default: false,
  },
});

const { t } = useI18n();

const STATUS_META = {
  [CONVERSATION_STATUS.OPEN]: {
    icon: 'i-woot-status-open',
    class: 'bg-n-blue-3 text-n-blue-11',
  },
  [CONVERSATION_STATUS.PENDING]: {
    icon: 'i-woot-status-pending',
    class: 'bg-n-amber-3 text-n-amber-11',
  },
  [CONVERSATION_STATUS.RESOLVED]: {
    icon: 'i-woot-status-resolved',
    class: 'bg-n-teal-3 text-n-teal-11',
  },
  [CONVERSATION_STATUS.SNOOZED]: {
    icon: 'i-woot-status-snoozed',
    class: 'bg-n-slate-3 text-n-slate-11',
  },
};

const meta = computed(
  () =>
    STATUS_META[props.status] || {
      icon: 'i-woot-status-empty',
      class: 'bg-n-slate-3 text-n-slate-11',
    }
);

const label = computed(() => {
  if (props.status === CONVERSATION_STATUS.OPEN)
    return t('CONVERSATION.STATUS.OPEN');
  if (props.status === CONVERSATION_STATUS.PENDING) {
    return t('CONVERSATION.STATUS.PENDING');
  }
  if (props.status === CONVERSATION_STATUS.RESOLVED) {
    return t('CONVERSATION.STATUS.RESOLVED');
  }
  if (props.status === CONVERSATION_STATUS.SNOOZED) {
    return t('CONVERSATION.STATUS.SNOOZED');
  }
  return props.status;
});
</script>

<template>
  <span
    v-tooltip.top="label"
    class="inline-flex items-center gap-1 font-medium rounded-md whitespace-nowrap"
    :class="[meta.class, compact ? 'p-1' : 'px-2 py-0.5 text-xs']"
  >
    <Icon :icon="meta.icon" :class="compact ? 'size-3.5' : 'size-3'" />
    <span v-if="!compact">{{ label }}</span>
  </span>
</template>
