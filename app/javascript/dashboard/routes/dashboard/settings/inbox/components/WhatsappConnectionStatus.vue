<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';

const props = defineProps({
  health: {
    type: Object,
    required: true,
  },
});

const { t } = useI18n();

const state = computed(() => props.health?.state || 'unknown');

const label = computed(() => {
  const labels = {
    connected: t('INBOX_MGMT.WHATSAPP_STATUS.CONNECTED'),
    connecting: t('INBOX_MGMT.WHATSAPP_STATUS.CONNECTING'),
    disconnected: t('INBOX_MGMT.WHATSAPP_STATUS.DISCONNECTED'),
  };
  return labels[state.value] || t('INBOX_MGMT.WHATSAPP_STATUS.UNKNOWN');
});

const dotClass = computed(() => {
  const colors = {
    connected: 'bg-n-teal-9',
    connecting: 'bg-n-amber-9',
    disconnected: 'bg-n-ruby-9',
  };
  return colors[state.value] || 'bg-n-slate-9';
});

const textClass = computed(() => {
  const colors = {
    connected: 'text-n-teal-11',
    connecting: 'text-n-amber-11',
    disconnected: 'text-n-ruby-11',
  };
  return colors[state.value] || 'text-n-slate-11';
});

const lastCheckedAt = computed(() => {
  const value = props.health?.last_checked_at;
  return value ? new Date(value).toLocaleString() : '';
});

const tooltip = computed(() => {
  if (!lastCheckedAt.value) return label.value;
  return `${label.value} · ${t('INBOX_MGMT.WHATSAPP_STATUS.LAST_CHECKED', {
    time: lastCheckedAt.value,
  })}`;
});
</script>

<template>
  <span
    v-tooltip.top="tooltip"
    class="inline-flex items-center min-w-0 gap-1.5"
    data-test-id="whatsapp-connection-status"
    :aria-label="tooltip"
  >
    <span class="rounded-full size-2 shrink-0" :class="dotClass" />
    <span class="truncate text-body-main" :class="textClass">
      {{ label }}
    </span>
  </span>
</template>
