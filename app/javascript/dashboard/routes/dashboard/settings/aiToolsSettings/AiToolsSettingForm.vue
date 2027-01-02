<script setup>
/* eslint-disable @intlify/vue-i18n/no-dynamic-keys */
import { computed, reactive, watch } from 'vue';
import { useI18n } from 'vue-i18n';

import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import { serializeJson } from './resourceConfig';

const props = defineProps({
  resourceConfig: {
    type: Object,
    required: true,
  },
  record: {
    type: Object,
    default: null,
  },
  isSaving: {
    type: Boolean,
    default: false,
  },
  uploadMaxBytes: {
    type: Number,
    default: null,
  },
});

const emit = defineEmits(['cancel', 'submit']);
const { t } = useI18n();

const form = reactive({});
const errors = reactive({});

const isFieldVisible = field => {
  const condition = field.showWhen;
  if (field.key === 'name' && !props.record && form.source_type === 'file') {
    return false;
  }
  if (field.requiresRecordKey && !props.record?.[field.requiresRecordKey]) {
    return false;
  }
  if (!condition) return true;
  const value = form[condition.key];
  if (condition.in) return condition.in.includes(value);
  return value === condition.value;
};

const visibleFields = computed(() =>
  props.resourceConfig.fields.filter(isFieldVisible)
);

const initialValue = field => {
  if (field.type === 'textFile') return '';

  if (props.record && Object.hasOwn(props.record, field.key)) {
    const value = props.record[field.key];
    if (field.type.startsWith('json')) {
      return value === null ? '' : serializeJson(value);
    }
    if (field.type === 'boolean') {
      return value ?? field.defaultValue ?? false;
    }
    if (field.type === 'lines') return (value || []).join('\n');
    return value ?? '';
  }

  if (field.type.startsWith('json')) {
    if (field.defaultValue !== undefined) {
      return serializeJson(field.defaultValue);
    }
    return '';
  }

  return field.defaultValue ?? '';
};

const resetForm = () => {
  Object.keys(form).forEach(key => delete form[key]);
  Object.keys(errors).forEach(key => delete errors[key]);
  props.resourceConfig.fields.forEach(field => {
    form[field.key] = initialValue(field);
  });
  form.files = [];
};

// New file sources are named after each uploaded file.
const isFileCreate = () => !props.record && form.source_type === 'file';

watch(() => props.record, resetForm, { immediate: true });

const handleFile = async (field, event) => {
  const selected = Array.from(event.target.files || []);
  if (!selected.length) return;
  const files = props.record ? selected.slice(0, 1) : selected;

  const clearFile = () => {
    form[field.key] = '';
    form.filename = '';
    form.content_type = '';
    form.byte_size = '';
    form.files = [];
  };

  const maxBytes = props.uploadMaxBytes || field.maxBytes || 2097152;
  const accepted = (field.accept || '')
    .split(',')
    .map(extension => extension.trim().toLowerCase())
    .filter(Boolean);

  for (const file of files) {
    if (file.size > maxBytes) {
      clearFile();
      errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.FILE_TOO_LARGE');
      return;
    }
    const name = (file.name || '').toLowerCase();
    if (
      accepted.length &&
      !accepted.some(extension => name.endsWith(extension))
    ) {
      clearFile();
      errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.FILE_TYPE');
      return;
    }
  }

  try {
    const read = file =>
      new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () =>
          resolve({
            filename: file.name,
            content_type: file.type || '',
            byte_size: file.size,
            file_data: String(reader.result || ''),
          });
        reader.onerror = () => reject(new Error('read failed'));
        reader.readAsDataURL(file);
      });
    const results = await Promise.all(files.map(read));
    form.files = results;
    const first = results[0];
    form[field.key] = first.file_data;
    form.filename = first.filename;
    form.content_type = first.content_type;
    form.byte_size = first.byte_size;
    delete errors[field.key];
  } catch {
    clearFile();
    errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.FILE_READ');
  }
};

const parseField = field => {
  const value = form[field.key];

  if (field.type.startsWith('json')) {
    if (!String(value).trim()) {
      if (field.required) {
        errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.REQUIRED');
        return { valid: false };
      }
      return { valid: true, value: null };
    }

    try {
      const parsed = JSON.parse(value);
      if (
        field.type === 'jsonObject' &&
        (parsed === null || Array.isArray(parsed) || typeof parsed !== 'object')
      ) {
        errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.JSON_OBJECT');
        return { valid: false };
      }
      if (field.required && parsed === null) {
        errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.NON_NULL_JSON');
        return { valid: false };
      }
      return { valid: true, value: parsed };
    } catch {
      errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.JSON');
      return { valid: false };
    }
  }

  if (field.type === 'textFile') {
    if (
      !String(value).trim() &&
      !props.record?.has_content &&
      !(form.files && form.files.length)
    ) {
      errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.FILE_REQUIRED');
      return { valid: false };
    }
    return { valid: true, value: String(value).trim() ? value : null };
  }

  if (field.type === 'hidden') {
    return { valid: true, value: value === '' ? null : value };
  }

  if (field.required && !String(value).trim()) {
    errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.REQUIRED');
    return { valid: false };
  }

  if (field.type === 'lines') {
    const lines = String(value)
      .split('\n')
      .map(line => line.trim())
      .filter(Boolean);
    return { valid: true, value: lines };
  }

  if (field.type === 'number') {
    if (String(value).trim() === '') return { valid: true, value: null };
    const number = Number(value);
    if (!Number.isInteger(number) || number < 1) {
      errors[field.key] = t('AI_TOOLS_SETTINGS.VALIDATION.POSITIVE_NUMBER');
      return { valid: false };
    }
    return { valid: true, value: number };
  }

  return { valid: true, value };
};

const submit = () => {
  Object.keys(errors).forEach(key => delete errors[key]);
  const payload = {};
  let valid = true;

  visibleFields.value.forEach(field => {
    const result = parseField(field);
    valid = valid && result.valid;
    if (result.valid) payload[field.key] = result.value;
  });

  // Send each file only once, or the base64 body exceeds the proxy limit.
  if (valid && isFileCreate()) {
    payload.files = form.files;
    delete payload.file_data;
  }
  if (valid) emit('submit', payload);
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
          { resource: t(resourceConfig.singular) }
        )
      "
    />

    <form
      class="flex flex-col w-full gap-5 px-8 pb-6 overflow-y-auto !self-stretch"
      @submit.prevent="submit"
    >
      <template v-for="field in visibleFields" :key="field.key">
        <div v-if="field.type === 'textFile'" class="flex flex-col gap-1">
          <label class="mb-0.5 text-heading-3 text-n-slate-12">
            {{ t(field.label) }}
          </label>
          <input
            type="file"
            :accept="field.accept"
            :multiple="!record"
            class="block w-full text-sm text-n-slate-11 file:mr-3 file:rounded-md file:border-0 file:bg-n-alpha-2 file:px-3 file:py-1.5 file:text-sm file:font-medium file:text-n-slate-12"
            @change="handleFile(field, $event)"
          />
          <p
            v-if="!record && form.files && form.files.length > 1"
            class="mb-0 text-xs text-n-slate-11"
          >
            {{ form.files.length }} files selected
          </p>
          <p v-if="errors[field.key]" class="mb-0 text-xs text-n-ruby-9">
            {{ errors[field.key] }}
          </p>
          <p v-else-if="field.hint" class="mb-0 text-xs text-n-slate-11">
            {{ t(field.hint) }}
          </p>
          <p v-if="record?.has_content" class="mb-0 text-xs text-n-slate-11">
            {{
              t('AI_TOOLS_SETTINGS.RAG.FILE_KEEP', {
                filename: record.filename || 'uploaded file',
              })
            }}
          </p>
        </div>

        <input
          v-else-if="field.type === 'hidden'"
          v-model="form[field.key]"
          type="hidden"
        />

        <Input
          v-else-if="field.type === 'text' || field.type === 'number'"
          v-model="form[field.key]"
          :type="field.type === 'number' ? 'number' : 'text'"
          :label="t(field.label)"
          :message="errors[field.key] || (field.hint ? t(field.hint) : '')"
          :message-type="errors[field.key] ? 'error' : 'info'"
          :disabled="field.readOnly && !!props.record"
        />

        <div v-else-if="field.type === 'select'" class="flex flex-col gap-1">
          <label class="mb-0.5 text-heading-3 text-n-slate-12">
            {{ t(field.label) }}
          </label>
          <Select
            v-model="form[field.key]"
            :options="field.options"
            :error="errors[field.key]"
            :disabled="field.readOnly && !!props.record"
            class="w-full [&>select]:w-full"
          />
          <p v-if="errors[field.key]" class="mb-0 text-xs text-n-ruby-9">
            {{ errors[field.key] }}
          </p>
        </div>

        <TextArea
          v-else-if="
            field.type === 'textarea' ||
            field.type === 'lines' ||
            field.type.startsWith('json')
          "
          v-model="form[field.key]"
          :label="t(field.label)"
          :message="errors[field.key] || (field.hint ? t(field.hint) : '')"
          :message-type="errors[field.key] ? 'error' : 'info'"
          auto-height
          resize
          :min-height="field.type.startsWith('json') ? '8rem' : '5rem'"
          max-height="20rem"
          :custom-text-area-class="
            field.type.startsWith('json') ? 'font-mono' : ''
          "
        />

        <div
          v-else-if="field.type === 'boolean'"
          class="flex items-start justify-between gap-4"
        >
          <div>
            <p class="mb-0 text-sm font-medium text-n-slate-12">
              {{ t(field.label) }}
            </p>
            <p v-if="field.hint" class="mt-1 mb-0 text-xs text-n-slate-11">
              {{ t(field.hint) }}
            </p>
          </div>
          <Switch v-model="form[field.key]" />
        </div>
      </template>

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
          :disabled="isSaving"
          :label="
            t(
              record
                ? 'AI_TOOLS_SETTINGS.FORM.UPDATE'
                : 'AI_TOOLS_SETTINGS.FORM.CREATE'
            )
          "
        />
      </div>
    </form>
  </div>
</template>
