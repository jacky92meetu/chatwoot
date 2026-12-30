<script setup>
/* eslint-disable @intlify/vue-i18n/no-dynamic-keys */
import { computed, onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useLiveRefresh } from 'dashboard/composables/useLiveRefresh';
import { useAlert } from 'dashboard/composables';
import { aiToolsSpokeConfigsAPI } from 'dashboard/api/aiToolsSettings';
import { notifyAiUsageChanged } from './usageEvents';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import VerticalTabs from 'dashboard/components-next/vertical-tabs/VerticalTabs.vue';

const props = defineProps({
  record: { type: Object, default: null },
  isSaving: { type: Boolean, default: false },
});
const emit = defineEmits(['cancel', 'submit']);
const { t } = useI18n();

const METHOD_OPTIONS = ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'].map(value => ({
  value,
  label: value,
}));

const activeTab = ref('ai');
const tabs = computed(() => [
  {
    id: 'ai',
    icon: 'i-lucide-sparkles',
    label: t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI_INSTRUCTIONS'),
  },
  {
    id: 'basic',
    icon: 'i-lucide-settings',
    label: t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.BASIC'),
  },
  {
    id: 'request',
    icon: 'i-lucide-send',
    label: t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.REQUEST'),
  },
  {
    id: 'parameters',
    icon: 'i-lucide-sliders-horizontal',
    label: t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.PARAMETERS'),
  },
  {
    id: 'test',
    icon: 'i-lucide-shield-check',
    label: t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.TITLE'),
  },
]);

const form = reactive({
  name: '',
  description: '',
  ai_intent_instruction: '',
  api_method: 'GET',
  api_url: '',
  api_body: '',
  ai_data_request_instruction: '',
  output_template: '',
  ai_output_instruction: '',
  is_active: true,
  is_destructive: false,
});
const errors = reactive({});
const headers = ref([]);
const params = ref([]);

const placeholders = (...texts) => {
  const names = [];
  texts.forEach(text => {
    (text || '').replace(/\{([A-Za-z0-9_]+)\}/g, (_, name) => {
      names.push(name);
      return _;
    });
  });
  return [...new Set(names)];
};

const valueText = value => {
  if (value === null || value === undefined) return '';
  return typeof value === 'string' ? value : JSON.stringify(value);
};

const reset = () => {
  const record = props.record || {};
  activeTab.value = 'ai';
  form.name = record.name || '';
  form.description = record.description || '';
  form.ai_intent_instruction = record.ai_intent_instruction || '';
  form.api_method = record.api_method || 'GET';
  form.api_url = record.api_url || '';
  form.api_body = record.api_body || '';
  form.ai_data_request_instruction = record.ai_data_request_instruction || '';
  form.output_template = record.output_template || '';
  form.ai_output_instruction = record.ai_output_instruction || '';
  form.is_active = record.is_active !== false;
  form.is_destructive =
    record.is_destructive === true || form.api_method === 'DELETE';
  headers.value = Object.entries(record.api_headers || {}).map(
    ([name, value]) => ({
      name,
      value: valueText(value),
    })
  );
  const existing = record.parameters || {};
  const names = new Set([
    ...Object.keys(existing),
    ...placeholders(form.api_url, form.api_body),
  ]);
  const required = record.required_parameters || [];
  params.value = [...names].map(name => ({
    name,
    value: valueText(existing[name]),
    required: required.includes(name),
  }));
  Object.keys(errors).forEach(key => delete errors[key]);
};

watch(() => props.record, reset, { immediate: true });

watch([() => form.api_url, () => form.api_body], () => {
  const names = placeholders(form.api_url, form.api_body);
  names.forEach(name => {
    if (!params.value.some(row => row.name === name)) {
      params.value.push({ name, value: '', required: false });
    }
  });
});

watch(
  () => form.api_method,
  method => {
    if (method === 'DELETE') form.is_destructive = true;
  }
);

// The auth header injected by an imported URL can only be changed from "Edit import URL".
const isAuthHeader = header =>
  Boolean(props.record?.auth_placeholder) &&
  String(header.value).includes(props.record.auth_placeholder);

const addHeader = () => headers.value.push({ name: '', value: '' });
const removeHeader = index => headers.value.splice(index, 1);
const addParam = () =>
  params.value.push({ name: '', value: '', required: false });
const removeParam = index => params.value.splice(index, 1);

const testInputs = reactive({});
const testResult = ref(null);
const isTesting = ref(false);
const verificationToken = ref('');

const inputRows = computed(() =>
  params.value.filter(row => row.name.trim() && String(row.value).trim() === '')
);

const buildApiHeaders = () => {
  const apiHeaders = {};
  headers.value.forEach(row => {
    if (row.name.trim()) apiHeaders[row.name.trim()] = row.value;
  });
  return apiHeaders;
};

const buildParameters = () => {
  const parameters = {};
  params.value.forEach(row => {
    if (row.name.trim() && String(row.value).trim() !== '') {
      parameters[row.name.trim()] = row.value;
    }
  });
  return parameters;
};

const buildRequiredParameters = () =>
  params.value
    .filter(row => row.required && row.name.trim())
    .map(row => row.name.trim());

// Any edit to what the AI calls invalidates the previous test.
watch(
  [
    () => form.api_method,
    () => form.api_url,
    () => form.api_body,
    () => JSON.stringify(headers.value),
    () => JSON.stringify(buildParameters()),
  ],
  () => {
    verificationToken.value = '';
    testResult.value = null;
  }
);

const runTest = async () => {
  if (!form.api_url.trim()) {
    errors.api_url = t('AI_TOOLS_SETTINGS.VALIDATION.REQUIRED');
    activeTab.value = 'request';
    return;
  }
  isTesting.value = true;
  verificationToken.value = '';
  try {
    const payload = {
      ai_tools_spoke_config: {
        api_method: form.api_method,
        api_url: form.api_url.trim(),
        api_body: form.api_body,
        api_headers: buildApiHeaders(),
        parameters: buildParameters(),
        required_parameters: buildRequiredParameters(),
      },
      inputs: { ...testInputs },
    };
    // Saved imported spokes keep their auth token private, so the tester needs
    // the spoke id to resolve the import's token placeholder while still
    // testing the edits currently in the form.
    if (props.record?.id) payload.id = props.record.id;
    const { data } = await aiToolsSpokeConfigsAPI.test(payload);
    testResult.value = data;
    verificationToken.value = data.verification_token || '';
  } catch (error) {
    testResult.value = {
      ok: false,
      error: error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'),
    };
  } finally {
    isTesting.value = false;
  }
};

const describeStatus = ref(null);
const isDescribing = ref(false);
const describeError = ref('');
const describeNote = ref(false);
const describeNoRequest = ref(false);
const GENERATED_FIELDS = [
  'ai_intent_instruction',
  'ai_data_request_instruction',
  'ai_output_instruction',
];
const FIELD_LIMITS = {
  ai_intent_instruction: 240,
  ai_data_request_instruction: 400,
  ai_output_instruction: 800,
};

const fieldLength = key => String(form[key] || '').length;
const fieldOverLimit = key => fieldLength(key) > FIELD_LIMITS[key];
const fieldMessage = (key, hintKey) => {
  const count = `(${fieldLength(key)}/${FIELD_LIMITS[key]})`;
  return fieldOverLimit(key)
    ? `${t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.TOO_LONG', { limit: FIELD_LIMITS[key] })} ${count}`
    : `${t(hintKey)} ${count}`;
};

const refreshDescribeStatus = async () => {
  try {
    const { data } = await aiToolsSpokeConfigsAPI.describeStatus();
    describeStatus.value = data;
  } catch (error) {
    describeStatus.value = null;
  }
};
const { startRefetching } = useLiveRefresh(refreshDescribeStatus, 10000);

onMounted(() => {
  refreshDescribeStatus();
  startRefetching();
});

const dailyReached = computed(
  () => !!describeStatus.value?.spoke_ai_describe_daily?.reached
);
const hasVerifyResponse = computed(
  () => !!(testResult.value?.ok && testResult.value?.preview)
);
const canGenerate = computed(() => !dailyReached.value && !isDescribing.value);
const generateLabel = computed(() => {
  if (isDescribing.value)
    return t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.GENERATING');
  const count =
    Number(describeStatus.value?.usage?.charges?.spoke_describe) || 0;
  return count > 0
    ? t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.GENERATE_CHARGED', { count })
    : t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.GENERATE');
});

const generateWithAI = async () => {
  describeError.value = '';
  describeNoRequest.value = false;
  if (!canGenerate.value) return;
  const filled = GENERATED_FIELDS.some(key => String(form[key]).trim());
  // eslint-disable-next-line no-alert
  if (
    filled &&
    !window.confirm(t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.CONFIRM'))
  ) {
    return;
  }
  isDescribing.value = true;
  try {
    const payload = {
      ai_tools_spoke_config: {
        name: form.name,
        description: form.description,
        api_method: form.api_method,
        api_url: form.api_url.trim(),
        api_body: form.api_body,
        api_headers: buildApiHeaders(),
        parameters: buildParameters(),
        required_parameters: buildRequiredParameters(),
      },
      preview: hasVerifyResponse.value ? testResult.value.preview : '',
      fields: GENERATED_FIELDS,
    };
    // A saved imported spoke has an import-scoped auth placeholder that the
    // describer must not treat as a customer input.
    if (props.record?.id) payload.id = props.record.id;
    const { data } = await aiToolsSpokeConfigsAPI.describe(payload);
    let filledAny = false;
    GENERATED_FIELDS.forEach(key => {
      if (data.suggestions?.[key]) {
        form[key] = data.suggestions[key];
        filledAny = true;
      }
    });
    describeNote.value = filledAny;
    describeNoRequest.value = !data.suggestions?.ai_data_request_instruction;
    if (filledAny) activeTab.value = 'ai';
    notifyAiUsageChanged();
  } catch (error) {
    const body = error?.response?.data || {};
    describeError.value = body.error || t('AI_TOOLS_SETTINGS.API.ERROR');
    useAlert(describeError.value);
  } finally {
    isDescribing.value = false;
    await refreshDescribeStatus();
  }
};

const canSubmit = computed(() => !props.isSaving);

const submit = () => {
  Object.keys(errors).forEach(key => delete errors[key]);
  if (!form.name.trim()) {
    errors.name = t('AI_TOOLS_SETTINGS.VALIDATION.REQUIRED');
    activeTab.value = 'basic';
  }
  if (!form.api_url.trim()) {
    errors.api_url = t('AI_TOOLS_SETTINGS.VALIDATION.REQUIRED');
    if (!errors.name) activeTab.value = 'request';
  }
  if (Object.keys(errors).length) return;

  const apiHeaders = buildApiHeaders();
  const parameters = buildParameters();

  emit('submit', {
    name: form.name.trim(),
    description: form.description,
    ai_intent_instruction: form.ai_intent_instruction,
    api_method: form.api_method,
    api_url: form.api_url.trim(),
    api_body: form.api_body,
    api_headers: apiHeaders,
    parameters,
    required_parameters: buildRequiredParameters(),
    output_template: form.output_template,
    ai_data_request_instruction: form.ai_data_request_instruction,
    ai_output_instruction: form.ai_output_instruction,
    is_active: form.is_active,
    is_destructive: form.is_destructive || form.api_method === 'DELETE',
    verification_token: verificationToken.value || undefined,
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
          { resource: t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.SINGULAR') }
        )
      "
    />
    <form
      class="flex flex-col flex-1 w-full min-h-0 !self-stretch !p-0"
      @submit.prevent="submit"
    >
      <div class="flex-1 min-h-0 px-8 py-5 overflow-y-auto">
        <VerticalTabs
          v-model="activeTab"
          :tabs="tabs"
          content-class="max-w-3xl"
        >
          <template #ai>
            <div class="flex flex-col gap-4">
              <div
                v-if="describeStatus?.spoke_ai_describe_enabled"
                class="flex flex-col gap-3 p-3 border rounded-lg border-n-strong bg-n-solid-2 shadow-sm"
              >
                <div class="flex flex-wrap items-start justify-between gap-3">
                  <div class="flex flex-col gap-1">
                    <h3 class="mb-0 text-sm font-medium text-n-slate-12">
                      {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.TITLE') }}
                    </h3>
                    <p class="mb-0 text-xs text-n-slate-11">
                      {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.HINT') }}
                    </p>
                  </div>
                  <Button
                    type="button"
                    sm
                    faded
                    icon="i-lucide-sparkles"
                    :label="generateLabel"
                    :is-loading="isDescribing"
                    :disabled="!canGenerate"
                    @click="generateWithAI"
                  />
                </div>
                <div class="flex flex-wrap gap-x-4 gap-y-1">
                  <p class="mb-0 text-xs font-medium text-n-slate-12">
                    {{
                      describeStatus.spoke_ai_describe_daily.limit
                        ? t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.USED', {
                            used: describeStatus.spoke_ai_describe_daily.used,
                            limit: describeStatus.spoke_ai_describe_daily.limit,
                          })
                        : t(
                            'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.USED_UNLIMITED',
                            {
                              used: describeStatus.spoke_ai_describe_daily.used,
                            }
                          )
                    }}
                  </p>
                  <p
                    v-if="!hasVerifyResponse"
                    class="mb-0 text-xs text-n-amber-11"
                  >
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.NEED_VERIFY') }}
                  </p>
                  <p v-if="dailyReached" class="mb-0 text-xs text-n-amber-11">
                    {{
                      t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.LIMIT_REACHED', {
                        limit: describeStatus.spoke_ai_describe_daily.limit,
                      })
                    }}
                  </p>
                  <p v-if="describeNote" class="mb-0 text-xs text-n-teal-11">
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.REVIEW') }}
                  </p>
                  <p
                    v-if="describeNoRequest && describeNote"
                    class="mb-0 text-xs text-n-slate-11"
                  >
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AI.NO_REQUEST') }}
                  </p>
                  <p v-if="describeError" class="mb-0 text-xs text-n-ruby-11">
                    {{ describeError }}
                  </p>
                </div>
              </div>
              <TextArea
                v-model="form.ai_intent_instruction"
                :label="t('AI_TOOLS_SETTINGS.FIELDS.AI_INTENT_INSTRUCTION')"
                :message="
                  fieldMessage(
                    'ai_intent_instruction',
                    'AI_TOOLS_SETTINGS.HINTS.SPOKE_AI_INTENT'
                  )
                "
                :message-type="
                  fieldOverLimit('ai_intent_instruction') ? 'error' : 'info'
                "
                auto-height
                min-height="4rem"
                max-height="12rem"
              />
              <TextArea
                v-model="form.ai_data_request_instruction"
                :label="
                  t('AI_TOOLS_SETTINGS.FIELDS.AI_DATA_REQUEST_INSTRUCTION')
                "
                :message="
                  fieldMessage(
                    'ai_data_request_instruction',
                    'AI_TOOLS_SETTINGS.HINTS.AI_DATA_REQUEST'
                  )
                "
                :message-type="
                  fieldOverLimit('ai_data_request_instruction')
                    ? 'error'
                    : 'info'
                "
                auto-height
                min-height="4rem"
                max-height="12rem"
              />
              <TextArea
                v-model="form.ai_output_instruction"
                :label="t('AI_TOOLS_SETTINGS.FIELDS.AI_OUTPUT_INSTRUCTION')"
                :message="
                  fieldMessage(
                    'ai_output_instruction',
                    'AI_TOOLS_SETTINGS.HINTS.AI_OUTPUT'
                  )
                "
                :message-type="
                  fieldOverLimit('ai_output_instruction') ? 'error' : 'info'
                "
                auto-height
                min-height="4rem"
                max-height="12rem"
              />
              <TextArea
                v-model="form.output_template"
                :label="t('AI_TOOLS_SETTINGS.FIELDS.OUTPUT_TEMPLATE')"
                :message="t('AI_TOOLS_SETTINGS.HINTS.OUTPUT_TEMPLATE')"
                message-type="info"
                auto-height
                min-height="4rem"
                max-height="12rem"
                custom-text-area-class="font-mono"
              />
            </div>
          </template>

          <template #basic>
            <div class="flex flex-col gap-4">
              <div class="grid grid-cols-1 gap-3 md:grid-cols-2">
                <div
                  class="flex items-start justify-between gap-4 p-3 border rounded-lg border-n-weak"
                >
                  <div class="flex flex-col gap-1">
                    <span class="text-sm font-medium text-n-slate-12">
                      {{ t('AI_TOOLS_SETTINGS.FIELDS.IS_ACTIVE') }}
                    </span>
                  </div>
                  <Switch v-model="form.is_active" />
                </div>
                <div
                  class="flex items-start justify-between gap-4 p-3 border rounded-lg border-n-weak"
                >
                  <div class="flex flex-col gap-1">
                    <span class="text-sm font-medium text-n-slate-12">
                      {{ t('AI_TOOLS_SETTINGS.FIELDS.IS_DESTRUCTIVE') }}
                    </span>
                    <span class="text-xs text-n-slate-11">
                      {{ t('AI_TOOLS_SETTINGS.HINTS.IS_DESTRUCTIVE') }}
                    </span>
                  </div>
                  <Switch
                    v-model="form.is_destructive"
                    :disabled="form.api_method === 'DELETE'"
                  />
                </div>
              </div>
              <Input
                v-model="form.name"
                :label="t('AI_TOOLS_SETTINGS.FIELDS.NAME')"
                :message="
                  errors.name || t('AI_TOOLS_SETTINGS.HINTS.SPOKE_NAME')
                "
                :message-type="errors.name ? 'error' : 'info'"
              />
              <TextArea
                v-model="form.description"
                :label="t('AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION')"
                :message="t('AI_TOOLS_SETTINGS.HINTS.SPOKE_DESCRIPTION')"
                message-type="info"
                auto-height
                min-height="4rem"
                max-height="12rem"
              />
            </div>
          </template>

          <template #request>
            <div class="flex flex-col gap-4">
              <div class="grid grid-cols-1 gap-3 md:grid-cols-[10rem_1fr]">
                <div class="flex flex-col min-w-0 gap-1">
                  <label class="mb-0.5 text-heading-3 text-n-slate-12">
                    {{ t('AI_TOOLS_SETTINGS.FIELDS.API_METHOD') }}
                  </label>
                  <Select
                    v-model="form.api_method"
                    class="!w-full [&>select]:!w-full [&>select]:!h-10 [&>select]:!py-2.5"
                    :options="METHOD_OPTIONS"
                  />
                </div>
                <Input
                  v-model="form.api_url"
                  :label="t('AI_TOOLS_SETTINGS.FIELDS.API_URL')"
                  :message="
                    errors.api_url || t('AI_TOOLS_SETTINGS.HINTS.API_URL')
                  "
                  :message-type="errors.api_url ? 'error' : 'info'"
                  placeholder="https://api.example.com/v1/items/{id}"
                />
              </div>

              <div class="flex flex-col gap-3">
                <div>
                  <p class="mb-0 text-sm font-medium text-n-slate-12">
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.HEADERS') }}
                  </p>
                  <p class="mb-0 text-xs text-n-slate-11">
                    {{ t('AI_TOOLS_SETTINGS.HINTS.SPOKE_HEADERS') }}
                  </p>
                </div>
                <div
                  v-for="(header, index) in headers"
                  :key="`header-${index}`"
                  class="grid grid-cols-1 gap-2 md:grid-cols-[1fr_1fr_auto]"
                >
                  <input
                    v-model="header.name"
                    :readonly="isAuthHeader(header)"
                    class="w-full h-10 px-3 py-2.5 text-sm rounded-lg outline outline-1 outline-offset-[-1px] outline-n-weak bg-n-alpha-black2"
                    :class="{
                      'opacity-60 cursor-not-allowed': isAuthHeader(header),
                    }"
                    :placeholder="
                      t(
                        'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AUTH_HEADER_PLACEHOLDER'
                      )
                    "
                  />
                  <p
                    v-if="isAuthHeader(header)"
                    class="flex items-center m-0 px-3 py-2 text-xs rounded-lg bg-n-alpha-black2 text-n-slate-11 md:col-span-2"
                  >
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AUTH_LOCKED_HINT') }}
                  </p>
                  <input
                    v-else
                    v-model="header.value"
                    class="w-full h-10 px-3 py-2.5 text-sm rounded-lg outline outline-1 outline-offset-[-1px] outline-n-weak bg-n-alpha-black2"
                    :placeholder="
                      t(
                        'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.AUTH_VALUE_PLACEHOLDER'
                      )
                    "
                  />
                  <button
                    v-if="!isAuthHeader(header)"
                    type="button"
                    class="px-2 text-xs text-n-ruby-11"
                    @click="removeHeader(index)"
                  >
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.REMOVE') }}
                  </button>
                </div>
                <div>
                  <Button
                    type="button"
                    size="sm"
                    faded
                    slate
                    icon="i-lucide-plus"
                    :label="t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.ADD_HEADER')"
                    @click="addHeader"
                  />
                </div>
              </div>

              <TextArea
                v-model="form.api_body"
                :label="t('AI_TOOLS_SETTINGS.FIELDS.API_BODY')"
                :message="t('AI_TOOLS_SETTINGS.HINTS.API_BODY')"
                message-type="info"
                auto-height
                min-height="5rem"
                max-height="14rem"
                custom-text-area-class="font-mono"
              />
            </div>
          </template>

          <template #parameters>
            <div class="flex flex-col gap-4">
              <div
                class="flex flex-col gap-3 p-3 border rounded-lg border-n-weak"
              >
                <div class="flex flex-col gap-1">
                  <p class="mb-0 text-xs text-n-slate-11">
                    {{ t('AI_TOOLS_SETTINGS.HINTS.SPOKE_PARAMETERS') }}
                  </p>
                  <p class="mb-0 text-xs text-n-slate-11">
                    {{
                      t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.CUSTOMER_PHONE_HINT', {
                        customer_phone: '{customer_phone}',
                        phone_number: '{phone_number}',
                        whatsapp_phone: '{whatsapp_phone}',
                      })
                    }}
                  </p>
                </div>
                <div
                  v-for="(param, index) in params"
                  :key="`param-${index}`"
                  class="grid grid-cols-1 gap-2 md:grid-cols-[1fr_1fr_auto_auto] md:items-center"
                >
                  <input
                    v-model="param.name"
                    class="w-full h-10 px-3 py-2.5 text-sm rounded-lg outline outline-1 outline-offset-[-1px] outline-n-weak bg-n-alpha-black2"
                    :placeholder="
                      t(
                        'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.PARAM_NAME_PLACEHOLDER'
                      )
                    "
                  />
                  <input
                    v-model="param.value"
                    class="w-full h-10 px-3 py-2.5 text-sm rounded-lg outline outline-1 outline-offset-[-1px] outline-n-weak bg-n-alpha-black2"
                    :placeholder="
                      t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.VALUE_PLACEHOLDER')
                    "
                  />
                  <div
                    class="flex items-center gap-1 text-xs text-n-slate-11 whitespace-nowrap"
                  >
                    <Switch v-model="param.required" />
                    <span>{{
                      t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.REQUIRED')
                    }}</span>
                  </div>
                  <button
                    type="button"
                    class="px-2 text-xs text-n-ruby-11"
                    @click="removeParam(index)"
                  >
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.REMOVE') }}
                  </button>
                </div>
                <div>
                  <Button
                    type="button"
                    size="sm"
                    faded
                    slate
                    icon="i-lucide-plus"
                    :label="t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.ADD_PARAMETER')"
                    @click="addParam"
                  />
                </div>
              </div>
            </div>
          </template>

          <template #test>
            <div class="flex flex-col gap-3">
              <h3 class="mb-0 text-sm font-medium text-n-slate-12">
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.TITLE') }}
              </h3>
              <p class="mb-0 text-xs text-n-slate-11">
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.DESCRIPTION') }}
              </p>
              <p v-if="record?.import_id" class="mb-0 text-xs text-n-slate-11">
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.IMPORT_AUTH') }}
              </p>
              <p class="mb-0 text-xs text-n-slate-11">
                {{
                  inputRows.length
                    ? t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.INPUTS')
                    : t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.NO_INPUTS')
                }}
              </p>
              <div
                v-for="row in inputRows"
                :key="`test-${row.name}`"
                class="grid grid-cols-1 gap-2 md:grid-cols-[10rem_1fr] md:items-center"
              >
                <span class="text-sm font-mono text-n-slate-12">{{
                  row.name
                }}</span>
                <input
                  v-model="testInputs[row.name]"
                  class="w-full h-10 px-3 py-2.5 text-sm rounded-lg outline outline-1 outline-offset-[-1px] outline-n-weak bg-n-alpha-black2"
                />
              </div>
              <div>
                <Button
                  type="button"
                  sm
                  :label="
                    isTesting
                      ? t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.RUNNING')
                      : t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.RUN')
                  "
                  :is-loading="isTesting"
                  @click="runTest"
                />
              </div>
              <div v-if="testResult" class="flex flex-col gap-2">
                <p
                  class="mb-0 text-sm font-medium"
                  :class="testResult.ok ? 'text-n-teal-11' : 'text-n-ruby-11'"
                >
                  {{
                    testResult.ok
                      ? t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.PASSED', {
                          status: testResult.status,
                          ms: testResult.ms,
                          bytes: testResult.bytes,
                          tokens: testResult.estimated_tokens,
                        })
                      : t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.FAILED', {
                          error: testResult.error,
                        })
                  }}
                </p>
                <p
                  v-if="
                    testResult.ok &&
                    testResult.estimated_tokens >
                      testResult.max_llm_input_tokens
                  "
                  class="mb-0 text-xs text-n-amber-11"
                >
                  {{
                    t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.TOO_BIG', {
                      max: testResult.max_llm_input_tokens,
                    })
                  }}
                </p>
                <template v-if="testResult.preview">
                  <p class="mb-0 text-xs text-n-slate-11">
                    {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.RESPONSE') }}
                  </p>
                  <code
                    class="block p-2 overflow-auto text-xs whitespace-pre-wrap rounded-lg max-h-48 bg-n-alpha-black2 text-n-slate-11 [overflow-wrap:anywhere]"
                  >
                    {{ testResult.preview }}
                  </code>
                </template>
              </div>
              <p
                v-if="!verificationToken && !record?.verified_at"
                class="mb-0 text-xs text-n-amber-11"
              >
                {{ t('AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TEST.SAVE_PENDING') }}
              </p>
            </div>
          </template>
        </VerticalTabs>
      </div>

      <div
        class="flex justify-end gap-2 px-8 py-4 border-t shrink-0 border-n-weak"
      >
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
