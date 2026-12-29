<script setup>
import Icon from 'dashboard/components-next/icon/Icon.vue';

defineProps({
  label: {
    type: String,
    required: true,
  },
  helpText: {
    type: String,
    default: '',
  },
  docsUrl: {
    type: String,
    default: '',
  },
  docsLabel: {
    type: String,
    default: '',
  },
});
</script>

<template>
  <div class="w-full py-2 mb-2 [interpolate-size:allow-keywords]">
    <div
      class="grid grid-cols-1 lg:grid-cols-8 gap-1.5 lg:gap-4 items-start lg:items-center"
    >
      <label class="text-heading-3 text-n-slate-12 col-span-1 lg:col-span-2">
        {{ label }}
      </label>
      <div class="col-span-1 lg:col-span-6">
        <slot />
      </div>
    </div>
    <div
      v-if="helpText || (docsUrl && docsLabel)"
      class="grid grid-cols-1 lg:grid-cols-8"
    >
      <div class="col-span-1 lg:col-span-2 invisible" />
      <div class="col-span-1 lg:col-span-6 ltr:ml-1 rtl:mr-1">
        <p v-if="helpText" class="mt-1.5 mb-0 text-label-small text-n-slate-11">
          {{ helpText }}
        </p>
        <a
          v-if="docsUrl && docsLabel"
          :href="docsUrl"
          target="_blank"
          rel="noopener noreferrer"
          class="inline-flex items-center w-fit gap-1 mt-1 text-sm font-medium text-n-blue-11 hover:underline"
        >
          {{ docsLabel }}
          <Icon
            icon="i-lucide-chevron-right"
            class="flex-shrink-0 text-n-blue-11 size-4"
          />
        </a>
      </div>
    </div>
    <slot name="extra" />
  </div>
</template>
