<script setup>
import { computed, onBeforeUnmount, onMounted, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useMapGetter } from 'dashboard/composables/store';
import { useStore } from 'vuex';

defineProps({
  isCollapsed: { type: Boolean, default: false },
});

const { t } = useI18n();
const store = useStore();
const quota = useMapGetter('aiQuota/getAiQuota');
const ragQuota = useMapGetter('aiQuota/getRagReindexQuota');
const currentAccountId = useMapGetter('getCurrentAccountId');

const formatNumber = value => Number(value || 0).toLocaleString();
const isCreditMode = computed(() => quota.value.mode === 'credit');
const usageParams = computed(() => ({
  used: formatNumber(quota.value.used),
  limit: formatNumber(quota.value.limit),
}));

const label = computed(() => {
  if (!quota.value.enabled) return '';
  if (quota.value.unlimited) return t('SIDEBAR_ITEMS.AI_QUOTA.UNLIMITED');
  if (quota.value.mode === 'credit') {
    return t('SIDEBAR_ITEMS.AI_QUOTA.BALANCE', {
      count: formatNumber(quota.value.remaining),
    });
  }
  return t('SIDEBAR_ITEMS.AI_QUOTA.USAGE', usageParams.value);
});

const compactLabel = computed(() =>
  quota.value.unlimited ? '∞' : formatNumber(quota.value.remaining)
);

const formatDate = value => (value ? new Date(value).toLocaleString() : '');

const tooltip = computed(() => {
  if (!quota.value.enabled) return '';
  const parts = [];
  if (quota.value.unlimited) {
    parts.push(t('SIDEBAR_ITEMS.AI_QUOTA.DETAIL_UNLIMITED'));
  } else if (quota.value.mode === 'credit') {
    parts.push(
      t('SIDEBAR_ITEMS.AI_QUOTA.DETAIL_BALANCE', {
        count: formatNumber(quota.value.remaining),
      })
    );
  } else {
    parts.push(t('SIDEBAR_ITEMS.AI_QUOTA.DETAIL_USAGE', usageParams.value));
  }
  if (!isCreditMode.value && quota.value.resetAt) {
    parts.push(
      t('SIDEBAR_ITEMS.AI_QUOTA.RESET', {
        date: formatDate(quota.value.resetAt),
      })
    );
  }
  if (ragQuota.value?.paused) {
    parts.push(
      t('SIDEBAR_ITEMS.AI_QUOTA.DETAIL_RAG_PAUSED', {
        pages: formatNumber(ragQuota.value.pending_pages),
      })
    );
  } else if (
    ragQuota.value &&
    !ragQuota.value.free &&
    ragQuota.value.tokens_used !== undefined &&
    ragQuota.value.tokens_used !== null
  ) {
    const key =
      ragQuota.value.mode === 'credit'
        ? 'SIDEBAR_ITEMS.AI_QUOTA.DETAIL_RAG_TOKENS_CREDIT'
        : 'SIDEBAR_ITEMS.AI_QUOTA.DETAIL_RAG_TOKENS_CYCLE';
    parts.push(
      t(key, {
        tokens: formatNumber(ragQuota.value.tokens_used),
        credits: formatNumber(ragQuota.value.credits_used),
        per: formatNumber(ragQuota.value.tokens_per_credit),
      })
    );
  }
  if (!isCreditMode.value && quota.value.used !== null) {
    const gapCredits = Number(quota.value.gap_fix_credits_used || 0);
    parts.push(
      t('SIDEBAR_ITEMS.AI_QUOTA.DETAIL_CHARGED', {
        replies: formatNumber(Math.max(quota.value.used - gapCredits, 0)),
        gap: formatNumber(gapCredits),
      })
    );
  } else if (quota.value.gap_fix_credits_used > 0) {
    parts.push(
      t('SIDEBAR_ITEMS.AI_QUOTA.DETAIL_GAP_FIX', {
        credits: formatNumber(quota.value.gap_fix_credits_used),
      })
    );
  }
  if (isCreditMode.value && quota.value.expiresAt) {
    parts.push(
      t('SIDEBAR_ITEMS.AI_QUOTA.EXPIRES', {
        date: formatDate(quota.value.expiresAt),
      })
    );
  }
  if (quota.value.exhausted) {
    parts.push(t('SIDEBAR_ITEMS.AI_QUOTA.EXHAUSTED'));
  }
  return parts.join(' · ');
});

const colorClass = computed(() => {
  if (quota.value.exhausted) return 'text-n-ruby-11 bg-n-ruby-2';
  if (quota.value.low) return 'text-n-amber-11 bg-n-amber-2';
  return 'text-n-slate-11 hover:bg-n-alpha-1';
});

const dotClass = computed(() => {
  if (quota.value.exhausted) return 'bg-n-ruby-9';
  if (quota.value.low) return 'bg-n-amber-9';
  return 'bg-n-teal-9';
});

let timer = null;

const refresh = () => {
  if (!currentAccountId.value) return;
  store.dispatch('aiQuota/get');
};
const onVisibilityChange = () => {
  if (document.visibilityState === 'visible') refresh();
};

onMounted(() => {
  refresh();
  timer = window.setInterval(() => {
    if (document.visibilityState === 'visible') refresh();
  }, 60000);
  document.addEventListener('visibilitychange', onVisibilityChange);
});

watch(currentAccountId, () => refresh());

onBeforeUnmount(() => {
  if (timer) window.clearInterval(timer);
  document.removeEventListener('visibilitychange', onVisibilityChange);
});
</script>

<template>
  <div v-if="quota.enabled" class="w-full px-1">
    <div
      v-tooltip.top="tooltip"
      role="status"
      :aria-label="tooltip"
      data-test-id="sidebar-ai-quota"
      class="flex items-center justify-center w-full gap-2 px-2 py-1 rounded-lg cursor-default"
      :class="[colorClass, isCollapsed ? 'flex-col' : 'justify-start']"
    >
      <span class="rounded-full size-2 shrink-0" :class="dotClass" />
      <span
        v-if="!isCollapsed"
        class="min-w-0 text-xs font-medium truncate"
        :title="tooltip"
      >
        {{ label }}
      </span>
      <span v-else class="text-[10px] font-semibold leading-none">
        {{ compactLabel }}
      </span>
    </div>
  </div>
</template>
