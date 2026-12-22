<script setup>
import { useI18n } from 'vue-i18n';
import PaginationFooter from 'dashboard/components-next/pagination/PaginationFooter.vue';
import { PAGE_SIZE_OPTIONS } from 'dashboard/composables/useListPagination';

defineProps({
  totalItems: { type: Number, required: true },
});

const page = defineModel('page', { type: Number, default: 1 });
const perPage = defineModel('perPage', { type: Number, default: 20 });

const { t } = useI18n();
</script>

<template>
  <div v-if="totalItems > 0" class="relative mt-4">
    <div class="flex items-center justify-end gap-2 px-6 pb-2">
      <label class="flex items-center gap-2 text-xs text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.PAGINATION.PER_PAGE') }}
        <select
          v-model.number="perPage"
          class="py-1 pl-2 pr-6 m-0 text-sm rounded-lg h-8 outline outline-1 outline-n-weak bg-n-alpha-black2"
        >
          <option v-for="size in PAGE_SIZE_OPTIONS" :key="size" :value="size">
            {{ size }}
          </option>
        </select>
      </label>
    </div>
    <PaginationFooter
      :current-page="page"
      :total-items="totalItems"
      :items-per-page="perPage"
      @update:current-page="page = $event"
    />
  </div>
</template>
