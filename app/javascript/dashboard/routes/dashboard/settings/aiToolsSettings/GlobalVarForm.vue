<script setup>
/* eslint-disable @intlify/vue-i18n/no-dynamic-keys */
import { computed, reactive, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';

const props = defineProps({
  record: { type: Object, default: null },
  isSaving: { type: Boolean, default: false },
});
const emit = defineEmits(['cancel', 'submit']);
const { t } = useI18n();

const form = reactive({
  name: '',
  description: '',
  value: '',
  is_secret: false,
  is_active: true,
});
const errors = reactive({});

const valueText = value => {
  if (value === null || value === undefined) return '';
  return typeof value === 'string' ? value : JSON.stringify(value, null, 2);
};

const reset = () => {
  const record = props.record || {};
  form.name = record.name || '';
  form.description = record.description || '';
  form.value = valueText(record.value);
  form.is_secret = record.is_secret === true;
  form.is_active = record.is_active !== false;
  Object.keys(errors).forEach(key => delete errors[key]);
};

watch(() => props.record, reset, { immediate: true });

const canSubmit = computed(() => !props.isSaving);

const parseValue = () => {
  const text = String(form.value);
  const trimmed = text.trim();
  if (!trimmed) return '';
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    try {
      return JSON.parse(trimmed);
    } catch {
      errors.value = t('AI_TOOLS_SETTINGS.VALIDATION.JSON');
      return null;
    }
  }
  if (/^(true|false|null|-?\d+(\.\d+)?)$/.test(trimmed)) {
    return JSON.parse(trimmed);
  }
  return text;
};

const submit = () => {
  Object.keys(errors).forEach(key => delete errors[key]);
  if (!form.name.trim()) errors.name = t('AI_TOOLS_SETTINGS.VALIDATION.REQUIRED');
  const value = parseValue();
  if (value === null) return;

  emit('submit', {
    name: form.name.trim(),
    description: form.description,
    value,
    is_secret: form.is_secret,
    is_active: form.is_active,
  });
};
</script>

<template>
  <div class="flex flex-col self-start w-full max-h-full">
    <woot-modal-header
      :header-title="
        t(
          record
            ? 'AI_TOOLS_SETTINGS.FORM.EDIT_TITLE'
            : 'AI_TOOLS_SETTINGS.FORM.ADD_TITLE',
          { resource: t('AI_TOOLS_SETTINGS.GLOBAL_VARS.SINGULAR') }
        )
      "
    />
    <form
      class="flex flex-col w-full gap-5 px-8 pb-6 overflow-y-auto !self-stretch"
      @submit.prevent="submit"
    >
      <Input
        v-model="form.name"
        :label="t('AI_TOOLS_SETTINGS.FIELDS.NAME')"
        :message="errors.name || t('AI_TOOLS_SETTINGS.HINTS.VARIABLE_NAME')"
        :message-type="errors.name ? 'error' : 'info'"
      />
      <TextArea
        v-model="form.value"
        :label="t('AI_TOOLS_SETTINGS.FIELDS.VALUE')"
        :message="errors.value || t('AI_TOOLS_SETTINGS.HINTS.FREE_VALUE')"
        :message-type="errors.value ? 'error' : 'info'"
        auto-height
        min-height="5rem"
        max-height="16rem"
        custom-text-area-class="font-mono"
      />
      <TextArea
        v-model="form.description"
        :label="t('AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION')"
        message-type="info"
        auto-height
        min-height="3rem"
        max-height="10rem"
      />
      <div class="flex items-center justify-between gap-4">
        <div>
          <p class="mb-0 text-sm font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.FIELDS.SECRET') }}
          </p>
          <p class="mt-1 mb-0 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.HINTS.SECRET') }}
          </p>
        </div>
        <Switch v-model="form.is_secret" />
      </div>
      <div class="flex items-center justify-between gap-4">
        <p class="mb-0 text-sm font-medium text-n-slate-12">
          {{ t('AI_TOOLS_SETTINGS.FIELDS.IS_ACTIVE') }}
        </p>
        <Switch v-model="form.is_active" />
      </div>

      <div class="flex justify-end gap-2 pt-2">
        <Button
          type="button"
          faded
          slate
          :label="t('AI_TOOLS_SETTINGS.FORM.CANCEL')"
          @click="emit('cancel')"
        />
        <Button
          type="submit"
          :is-loading="isSaving"
          :disabled="!canSubmit"
          :label="
            t(record ? 'AI_TOOLS_SETTINGS.FORM.UPDATE' : 'AI_TOOLS_SETTINGS.FORM.CREATE')
          "
        />
      </div>
    </form>
  </div>
</template>
