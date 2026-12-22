<script setup>
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';

defineProps({
  count: { type: Number, default: 0 },
  actions: { type: Array, default: () => [] },
  busy: { type: Boolean, default: false },
});
const emit = defineEmits(['action', 'clear']);
const { t } = useI18n();
</script>

<template>
  <div
    v-if="count"
    class="flex flex-wrap items-center gap-2 p-3 mb-3 text-sm rounded-xl bg-n-alpha-2"
  >
    <span class="font-medium text-n-slate-12">
      {{ t('AI_TOOLS_SETTINGS.BULK.SELECTED', { count }) }}
    </span>
    <Button
      v-for="action in actions"
      :key="action.key"
      size="sm"
      :label="t(action.label)"
      :icon="action.icon"
      :ruby="action.danger"
      :faded="action.danger"
      :slate="!action.danger"
      :is-loading="busy"
      @click="emit('action', action.key)"
    />
    <Button
      size="sm"
      faded
      slate
      :label="t('AI_TOOLS_SETTINGS.BULK.CLEAR')"
      @click="emit('clear')"
    />
  </div>
</template>
