<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import Icon from 'next/icon/Icon.vue';
import ChannelIcon from 'next/icon/ChannelIcon.vue';
import { getInboxIdentifier } from 'dashboard/helper/inbox';
import SidebarUnreadBadge from './SidebarUnreadBadge.vue';

const props = defineProps({
  label: {
    type: String,
    required: true,
  },
  // eslint-disable-next-line vue/no-unused-properties
  active: {
    type: Boolean,
    default: false,
  },
  inbox: {
    type: Object,
    required: true,
  },
  badgeCount: {
    type: [Number, String],
    default: 0,
  },
});

const { t } = useI18n();

const IDENTIFIER_SEPARATOR = '·';

const reauthorizationRequired = computed(() => {
  return props.inbox.reauthorization_required;
});

const channelIdentifier = computed(() => getInboxIdentifier(props.inbox));

const whatsappHealth = computed(() => props.inbox.whatsapp_health);

const showWhatsappHealth = computed(
  () => props.inbox.personal_whatsapp && !!whatsappHealth.value
);

const whatsappHealthState = computed(
  () => whatsappHealth.value?.state || 'unknown'
);

const whatsappHealthClass = computed(() => {
  const colors = {
    connected: 'bg-n-teal-9',
    connecting: 'bg-n-amber-9',
    disconnected: 'bg-n-ruby-9',
  };
  return colors[whatsappHealthState.value] || 'bg-n-slate-9';
});

const whatsappHealthLabel = computed(() => {
  const labels = {
    connected: t('SIDEBAR.WHATSAPP_HEALTH.CONNECTED'),
    connecting: t('SIDEBAR.WHATSAPP_HEALTH.CONNECTING'),
    disconnected: t('SIDEBAR.WHATSAPP_HEALTH.DISCONNECTED'),
  };
  return (
    labels[whatsappHealthState.value] || t('SIDEBAR.WHATSAPP_HEALTH.UNKNOWN')
  );
});

const whatsappHealthTooltip = computed(() => {
  const lastChecked = whatsappHealth.value?.last_checked_at;
  if (!lastChecked) return whatsappHealthLabel.value;

  const time = new Date(lastChecked).toLocaleString();
  return `${whatsappHealthLabel.value} · ${t(
    'SIDEBAR.WHATSAPP_HEALTH.LAST_CHECKED',
    { time }
  )}`;
});

const rowTitle = computed(() =>
  channelIdentifier.value
    ? `${props.label} ${IDENTIFIER_SEPARATOR} ${channelIdentifier.value}`
    : props.label
);
</script>

<template>
  <span class="size-4 grid place-content-center rounded-full">
    <ChannelIcon :inbox="inbox" class="size-4" />
  </span>
  <div
    :title="rowTitle"
    class="flex-1 truncate min-w-0"
    data-test-id="channel-leaf-label"
  >
    {{ label }}
    <template v-if="channelIdentifier">
      <span aria-hidden="true" class="text-n-slate-9 mx-0.5">
        {{ IDENTIFIER_SEPARATOR }}
      </span>
      <bdi dir="auto" class="text-n-slate-9" data-test-id="channel-identifier">
        {{ channelIdentifier }}
      </bdi>
    </template>
  </div>
  <span
    v-if="showWhatsappHealth"
    v-tooltip.top-end="whatsappHealthTooltip"
    class="grid place-content-center size-4 shrink-0"
    :aria-label="whatsappHealthTooltip"
  >
    <span class="size-2 rounded-full" :class="whatsappHealthClass" />
  </span>
  <SidebarUnreadBadge :count="badgeCount" />
  <div
    v-if="reauthorizationRequired"
    v-tooltip.top-end="$t('SIDEBAR.REAUTHORIZE')"
    class="grid place-content-center size-5 bg-n-ruby-5/60 rounded-full"
  >
    <Icon icon="i-woot-alert" class="size-3 text-n-ruby-9" />
  </div>
</template>
