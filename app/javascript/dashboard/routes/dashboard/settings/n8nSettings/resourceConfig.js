import {
  n8nHubConfigsAPI,
  n8nHubGlobalVarsAPI,
  n8nRagSourcesAPI,
  n8nSpokeConfigsAPI,
} from 'dashboard/api/n8nSettings';

const CONFIG_TYPE_OPTIONS = [
  'intent',
  'spoke',
  'model',
  'message',
  'instruction',
  'report',
  'rag_engine',
].map(value => ({ value, label: value }));

const activeField = {
  key: 'is_active',
  type: 'boolean',
  label: 'N8N_SETTINGS.FIELDS.IS_ACTIVE',
  defaultValue: true,
};

export const RESOURCE_CONFIGS = {
  hubConfigs: {
    api: n8nHubConfigsAPI,
    paramKey: 'n8n_hub_config',
    key: 'hubConfigs',
    title: 'N8N_SETTINGS.HUB_CONFIGS.TITLE',
    description: 'N8N_SETTINGS.HUB_CONFIGS.DESCRIPTION',
    singular: 'N8N_SETTINGS.HUB_CONFIGS.SINGULAR',
    showOpenRouter: true,
    columns: [
      { key: 'name', label: 'N8N_SETTINGS.FIELDS.NAME' },
      { key: 'config_type', label: 'N8N_SETTINGS.FIELDS.CONFIG_TYPE' },
      {
        key: 'description',
        label: 'N8N_SETTINGS.FIELDS.DESCRIPTION',
        type: 'text',
      },
      {
        key: 'effective_value',
        label: 'N8N_SETTINGS.FIELDS.VALUE',
        type: 'effectiveJson',
      },
      {
        key: 'is_active',
        label: 'N8N_SETTINGS.FIELDS.STATUS',
        type: 'boolean',
      },
    ],
    fields: [
      {
        key: 'name',
        type: 'text',
        label: 'N8N_SETTINGS.FIELDS.NAME',
        required: true,
        readOnly: true,
      },
      {
        key: 'config_type',
        type: 'select',
        label: 'N8N_SETTINGS.FIELDS.CONFIG_TYPE',
        required: true,
        readOnly: true,
        options: CONFIG_TYPE_OPTIONS,
      },
      {
        key: 'description',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.DESCRIPTION',
      },
      {
        key: 'value',
        type: 'jsonObject',
        label: 'N8N_SETTINGS.FIELDS.VALUE_OVERRIDE',
        hint: 'N8N_SETTINGS.HINTS.OPTIONAL_OBJECT',
        nullable: true,
      },
      {
        key: 'default_value',
        type: 'jsonObject',
        label: 'N8N_SETTINGS.FIELDS.DEFAULT_VALUE',
        hint: 'N8N_SETTINGS.HINTS.REQUIRED_OBJECT',
        required: true,
        defaultValue: {},
      },
      activeField,
    ],
  },
  globalVars: {
    api: n8nHubGlobalVarsAPI,
    paramKey: 'n8n_hub_global_var',
    key: 'globalVars',
    title: 'N8N_SETTINGS.GLOBAL_VARS.TITLE',
    description: 'N8N_SETTINGS.GLOBAL_VARS.DESCRIPTION',
    singular: 'N8N_SETTINGS.GLOBAL_VARS.SINGULAR',
    columns: [
      { key: 'name', label: 'N8N_SETTINGS.FIELDS.NAME' },
      {
        key: 'description',
        label: 'N8N_SETTINGS.FIELDS.DESCRIPTION',
        type: 'text',
      },
      {
        key: 'value',
        label: 'N8N_SETTINGS.FIELDS.VALUE',
        type: 'freeValue',
      },
      {
        key: 'is_active',
        label: 'N8N_SETTINGS.FIELDS.STATUS',
        type: 'boolean',
      },
    ],
    fields: [
      {
        key: 'name',
        type: 'text',
        label: 'N8N_SETTINGS.FIELDS.NAME',
        hint: 'N8N_SETTINGS.HINTS.VARIABLE_NAME',
        required: true,
      },
      {
        key: 'value',
        type: 'freeValue',
        label: 'N8N_SETTINGS.FIELDS.VALUE',
        hint: 'N8N_SETTINGS.HINTS.FREE_VALUE',
        required: true,
      },
      {
        key: 'description',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.DESCRIPTION',
      },
      {
        key: 'is_secret',
        type: 'boolean',
        label: 'N8N_SETTINGS.FIELDS.SECRET',
        hint: 'N8N_SETTINGS.HINTS.SECRET',
        defaultValue: false,
      },
      activeField,
    ],
  },
  spokeConfigs: {
    api: n8nSpokeConfigsAPI,
    paramKey: 'n8n_spoke_config',
    key: 'spokeConfigs',
    title: 'N8N_SETTINGS.SPOKE_CONFIGS.TITLE',
    description: 'N8N_SETTINGS.SPOKE_CONFIGS.DESCRIPTION',
    singular: 'N8N_SETTINGS.SPOKE_CONFIGS.SINGULAR',
    columns: [
      { key: 'name', label: 'N8N_SETTINGS.FIELDS.NAME' },
      {
        key: 'description',
        label: 'N8N_SETTINGS.FIELDS.DESCRIPTION',
        type: 'text',
      },
      {
        key: 'api_method',
        label: 'N8N_SETTINGS.FIELDS.API_METHOD',
        type: 'text',
      },
      {
        key: 'api_url',
        label: 'N8N_SETTINGS.FIELDS.API_URL',
        type: 'text',
      },
      {
        key: 'source',
        label: 'N8N_SETTINGS.FIELDS.SOURCE',
        type: 'text',
      },
      {
        key: 'status',
        label: 'N8N_SETTINGS.FIELDS.STATUS',
        type: 'spokeStatus',
      },
    ],
    fields: [
      {
        key: 'name',
        type: 'text',
        label: 'N8N_SETTINGS.FIELDS.NAME',
        required: true,
      },
      {
        key: 'description',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.DESCRIPTION',
      },
      {
        key: 'ai_intent_instruction',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.AI_INTENT_INSTRUCTION',
      },
      {
        key: 'parameters',
        type: 'jsonObject',
        label: 'N8N_SETTINGS.FIELDS.PARAMETERS',
        hint: 'N8N_SETTINGS.HINTS.REQUIRED_OBJECT',
        required: true,
        defaultValue: {},
      },
      {
        key: 'api_template',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.API_TEMPLATE',
        required: true,
      },
      {
        key: 'response_template',
        type: 'json',
        label: 'N8N_SETTINGS.FIELDS.RESPONSE_TEMPLATE',
        hint: 'N8N_SETTINGS.HINTS.OPTIONAL_JSON',
        nullable: true,
      },
      {
        key: 'output_template',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.OUTPUT_TEMPLATE',
      },
      {
        key: 'ai_data_request_instruction',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.AI_DATA_REQUEST_INSTRUCTION',
      },
      {
        key: 'ai_output_instruction',
        type: 'textarea',
        label: 'N8N_SETTINGS.FIELDS.AI_OUTPUT_INSTRUCTION',
      },
      activeField,
    ],
  },
};

RESOURCE_CONFIGS.ragSources = {
  api: n8nRagSourcesAPI,
  paramKey: 'n8n_rag_source',
  key: 'ragSources',
  panel: 'rag',
  title: 'N8N_SETTINGS.RAG.TITLE',
  description: 'N8N_SETTINGS.RAG.DESCRIPTION',
  singular: 'N8N_SETTINGS.RAG.SINGULAR',
  columns: [
    { key: 'name', label: 'N8N_SETTINGS.FIELDS.NAME' },
    {
      key: 'source_type',
      label: 'N8N_SETTINGS.RAG.SOURCE_TYPE',
      type: 'text',
    },
    { key: 'url', label: 'N8N_SETTINGS.RAG.URL', type: 'text' },
    { key: 'filename', label: 'N8N_SETTINGS.RAG.FILE', type: 'text' },
    {
      key: 'pages',
      label: 'N8N_SETTINGS.FIELDS.INDEXED_PAGES',
      type: 'number',
    },
    {
      key: 'enabled',
      label: 'N8N_SETTINGS.FIELDS.SEARCH_ENABLED',
      type: 'boolean',
    },
    {
      key: 'reindex_enabled',
      label: 'N8N_SETTINGS.FIELDS.REINDEX_ENABLED',
      type: 'boolean',
    },
  ],
  fields: [
    {
      key: 'source_type',
      type: 'select',
      label: 'N8N_SETTINGS.RAG.SOURCE_TYPE',
      hint: 'N8N_SETTINGS.RAG.SOURCE_TYPE_HINT',
      required: true,
      defaultValue: 'website',
      options: [
        { value: 'website', label: 'Website (crawl)' },
        { value: 'url', label: 'Cloud document / URL' },
        { value: 'file', label: 'Local text file' },
      ],
    },
    {
      key: 'name',
      type: 'text',
      label: 'N8N_SETTINGS.FIELDS.NAME',
      required: true,
    },
    {
      key: 'url',
      type: 'text',
      label: 'N8N_SETTINGS.RAG.URL',
      hint: 'N8N_SETTINGS.RAG.URL_HINT',
      required: true,
      showWhen: { key: 'source_type', in: ['website', 'url'] },
    },
    {
      key: 'file_data',
      type: 'textFile',
      label: 'N8N_SETTINGS.RAG.FILE',
      hint: 'N8N_SETTINGS.RAG.FILE_HINT',
      accept:
        '.pdf,.doc,.docx,.pptx,.xlsx,.odt,.txt,.md,.markdown,.csv,.json,.xml,.yaml,.yml,.log,.html,.htm,.mp3,.wav,.m4a,.aac,.ogg,.flac,.mp4,.m4v,.mov,.webm,.avi',
      maxBytes: 10485760,
      showWhen: { key: 'source_type', in: ['file'] },
    },
    {
      key: 'content',
      type: 'textarea',
      label: 'N8N_SETTINGS.RAG.FILE_TEXT',
      hint: 'N8N_SETTINGS.RAG.FILE_TEXT_HINT',
      requiresRecordKey: 'editable_text',
      showWhen: { key: 'source_type', in: ['file'] },
    },
    { key: 'filename', type: 'hidden' },
    { key: 'content_type', type: 'hidden' },
    { key: 'byte_size', type: 'hidden' },
    {
      key: 'max_pages',
      type: 'number',
      label: 'N8N_SETTINGS.RAG.MAX_PAGES',
      hint: 'N8N_SETTINGS.RAG.MAX_PAGES_HINT',
      showWhen: { key: 'source_type', in: ['website'] },
    },
    {
      key: 'exclude',
      type: 'lines',
      label: 'N8N_SETTINGS.RAG.EXCLUDE',
      hint: 'N8N_SETTINGS.RAG.EXCLUDE_HINT',
      showWhen: { key: 'source_type', in: ['website'] },
    },
    {
      key: 'selector',
      type: 'text',
      label: 'N8N_SETTINGS.RAG.SELECTOR',
      hint: 'N8N_SETTINGS.RAG.SELECTOR_HINT',
      showWhen: { key: 'source_type', in: ['website', 'url'] },
    },
    {
      key: 'enabled',
      type: 'boolean',
      label: 'N8N_SETTINGS.RAG.ENABLED',
      defaultValue: true,
    },
    {
      key: 'reindex_enabled',
      type: 'boolean',
      label: 'N8N_SETTINGS.RAG.REINDEX_ENABLED',
      hint: 'N8N_SETTINGS.RAG.REINDEX_ENABLED_HINT',
      defaultValue: true,
      showWhen: { key: 'source_type', in: ['website', 'url'] },
    },
  ],
};

export const serializeJson = value => JSON.stringify(value, null, 2);
