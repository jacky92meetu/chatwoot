<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAccount } from 'dashboard/composables/useAccount';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const { t } = useI18n();
const { currentAccount } = useAccount();
const visible = computed(() => currentAccount.value?.ai_enabled === false);
</script>

<template>
  <div
    v-if="visible"
    class="flex items-start gap-2 p-3 mb-3 text-sm border rounded-lg border-n-amber-4 bg-n-amber-3 text-n-amber-11"
  >
    <Icon icon="i-lucide-pause-circle" class="flex-shrink-0 mt-0.5 size-4" />
    <p class="mb-0">
      {{ t('AI_TOOLS_SETTINGS.AI_DISABLED_NOTICE') }}
    </p>
  </div>
</template>
