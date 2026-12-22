import {
  aiToolsHubConfigsAPI,
  aiToolsHubGlobalVarsAPI,
  aiToolsRagSourcesAPI,
  aiToolsSpokeConfigsAPI,
} from 'dashboard/api/aiToolsSettings';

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
  label: 'AI_TOOLS_SETTINGS.FIELDS.IS_ACTIVE',
  defaultValue: true,
};

export const RESOURCE_CONFIGS = {
  hubConfigs: {
    api: aiToolsHubConfigsAPI,
    paramKey: 'ai_tools_hub_config',
    key: 'hubConfigs',
    title: 'AI_TOOLS_SETTINGS.HUB_CONFIGS.TITLE',
    description: 'AI_TOOLS_SETTINGS.HUB_CONFIGS.DESCRIPTION',
    singular: 'AI_TOOLS_SETTINGS.HUB_CONFIGS.SINGULAR',
    showOpenRouter: true,
    columns: [
      { key: 'name', label: 'AI_TOOLS_SETTINGS.FIELDS.NAME' },
      { key: 'config_type', label: 'AI_TOOLS_SETTINGS.FIELDS.CONFIG_TYPE' },
      {
        key: 'description',
        label: 'AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION',
        type: 'text',
      },
      {
        key: 'effective_value',
        label: 'AI_TOOLS_SETTINGS.FIELDS.VALUE',
        type: 'effectiveJson',
      },
      {
        key: 'is_active',
        label: 'AI_TOOLS_SETTINGS.FIELDS.STATUS',
        type: 'boolean',
      },
    ],
    fields: [
      {
        key: 'name',
        type: 'text',
        label: 'AI_TOOLS_SETTINGS.FIELDS.NAME',
        required: true,
        readOnly: true,
      },
      {
        key: 'config_type',
        type: 'select',
        label: 'AI_TOOLS_SETTINGS.FIELDS.CONFIG_TYPE',
        required: true,
        readOnly: true,
        options: CONFIG_TYPE_OPTIONS,
      },
      {
        key: 'description',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION',
      },
      {
        key: 'value',
        type: 'jsonObject',
        label: 'AI_TOOLS_SETTINGS.FIELDS.VALUE_OVERRIDE',
        hint: 'AI_TOOLS_SETTINGS.HINTS.OPTIONAL_OBJECT',
        nullable: true,
      },
      {
        key: 'default_value',
        type: 'jsonObject',
        label: 'AI_TOOLS_SETTINGS.FIELDS.DEFAULT_VALUE',
        hint: 'AI_TOOLS_SETTINGS.HINTS.REQUIRED_OBJECT',
        required: true,
        defaultValue: {},
      },
      activeField,
    ],
  },
  globalVars: {
    api: aiToolsHubGlobalVarsAPI,
    paramKey: 'ai_tools_hub_global_var',
    key: 'globalVars',
    title: 'AI_TOOLS_SETTINGS.GLOBAL_VARS.TITLE',
    description: 'AI_TOOLS_SETTINGS.GLOBAL_VARS.DESCRIPTION',
    singular: 'AI_TOOLS_SETTINGS.GLOBAL_VARS.SINGULAR',
    columns: [
      { key: 'name', label: 'AI_TOOLS_SETTINGS.FIELDS.NAME' },
      {
        key: 'description',
        label: 'AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION',
        type: 'text',
      },
      {
        key: 'value',
        label: 'AI_TOOLS_SETTINGS.FIELDS.VALUE',
        type: 'freeValue',
      },
      {
        key: 'is_active',
        label: 'AI_TOOLS_SETTINGS.FIELDS.STATUS',
        type: 'boolean',
      },
    ],
    fields: [
      {
        key: 'name',
        type: 'text',
        label: 'AI_TOOLS_SETTINGS.FIELDS.NAME',
        hint: 'AI_TOOLS_SETTINGS.HINTS.VARIABLE_NAME',
        required: true,
      },
      {
        key: 'value',
        type: 'freeValue',
        label: 'AI_TOOLS_SETTINGS.FIELDS.VALUE',
        hint: 'AI_TOOLS_SETTINGS.HINTS.FREE_VALUE',
        required: true,
      },
      {
        key: 'description',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION',
      },
      {
        key: 'is_secret',
        type: 'boolean',
        label: 'AI_TOOLS_SETTINGS.FIELDS.SECRET',
        hint: 'AI_TOOLS_SETTINGS.HINTS.SECRET',
        defaultValue: false,
      },
      activeField,
    ],
  },
  spokeConfigs: {
    api: aiToolsSpokeConfigsAPI,
    paramKey: 'ai_tools_spoke_config',
    key: 'spokeConfigs',
    title: 'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.TITLE',
    description: 'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.DESCRIPTION',
    singular: 'AI_TOOLS_SETTINGS.SPOKE_CONFIGS.SINGULAR',
    columns: [
      { key: 'name', label: 'AI_TOOLS_SETTINGS.FIELDS.NAME' },
      {
        key: 'description',
        label: 'AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION',
        type: 'text',
      },
      {
        key: 'api_method',
        label: 'AI_TOOLS_SETTINGS.FIELDS.API_METHOD',
        type: 'text',
      },
      {
        key: 'api_url',
        label: 'AI_TOOLS_SETTINGS.FIELDS.API_URL',
        type: 'text',
      },
      {
        key: 'source',
        label: 'AI_TOOLS_SETTINGS.FIELDS.SOURCE',
        type: 'text',
      },
      {
        key: 'status',
        label: 'AI_TOOLS_SETTINGS.FIELDS.STATUS',
        type: 'spokeStatus',
      },
    ],
    fields: [
      {
        key: 'name',
        type: 'text',
        label: 'AI_TOOLS_SETTINGS.FIELDS.NAME',
        required: true,
      },
      {
        key: 'description',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.DESCRIPTION',
      },
      {
        key: 'ai_intent_instruction',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.AI_INTENT_INSTRUCTION',
      },
      {
        key: 'parameters',
        type: 'jsonObject',
        label: 'AI_TOOLS_SETTINGS.FIELDS.PARAMETERS',
        hint: 'AI_TOOLS_SETTINGS.HINTS.REQUIRED_OBJECT',
        required: true,
        defaultValue: {},
      },
      {
        key: 'api_template',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.API_TEMPLATE',
        required: true,
      },
      {
        key: 'response_template',
        type: 'json',
        label: 'AI_TOOLS_SETTINGS.FIELDS.RESPONSE_TEMPLATE',
        hint: 'AI_TOOLS_SETTINGS.HINTS.OPTIONAL_JSON',
        nullable: true,
      },
      {
        key: 'output_template',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.OUTPUT_TEMPLATE',
      },
      {
        key: 'ai_data_request_instruction',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.AI_DATA_REQUEST_INSTRUCTION',
      },
      {
        key: 'ai_output_instruction',
        type: 'textarea',
        label: 'AI_TOOLS_SETTINGS.FIELDS.AI_OUTPUT_INSTRUCTION',
      },
      activeField,
    ],
  },
};

RESOURCE_CONFIGS.ragSources = {
  api: aiToolsRagSourcesAPI,
  paramKey: 'ai_tools_rag_source',
  key: 'ragSources',
  panel: 'rag',
  title: 'AI_TOOLS_SETTINGS.RAG.TITLE',
  description: 'AI_TOOLS_SETTINGS.RAG.DESCRIPTION',
  singular: 'AI_TOOLS_SETTINGS.RAG.SINGULAR',
  columns: [
    { key: 'name', label: 'AI_TOOLS_SETTINGS.FIELDS.NAME' },
    {
      key: 'source_type',
      label: 'AI_TOOLS_SETTINGS.RAG.SOURCE_TYPE',
      type: 'text',
    },
    { key: 'url', label: 'AI_TOOLS_SETTINGS.RAG.URL', type: 'text' },
    { key: 'filename', label: 'AI_TOOLS_SETTINGS.RAG.FILE', type: 'text' },
    {
      key: 'pages',
      label: 'AI_TOOLS_SETTINGS.FIELDS.INDEXED_PAGES',
      type: 'number',
    },
    {
      key: 'enabled',
      label: 'AI_TOOLS_SETTINGS.FIELDS.SEARCH_ENABLED',
      type: 'boolean',
    },
    {
      key: 'reindex_enabled',
      label: 'AI_TOOLS_SETTINGS.FIELDS.REINDEX_ENABLED',
      type: 'boolean',
    },
  ],
  fields: [
    {
      key: 'source_type',
      type: 'select',
      label: 'AI_TOOLS_SETTINGS.RAG.SOURCE_TYPE',
      hint: 'AI_TOOLS_SETTINGS.RAG.SOURCE_TYPE_HINT',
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
      label: 'AI_TOOLS_SETTINGS.FIELDS.NAME',
      required: true,
    },
    {
      key: 'url',
      type: 'text',
      label: 'AI_TOOLS_SETTINGS.RAG.URL',
      hint: 'AI_TOOLS_SETTINGS.RAG.URL_HINT',
      required: true,
      showWhen: { key: 'source_type', in: ['website', 'url'] },
    },
    {
      key: 'file_data',
      type: 'textFile',
      label: 'AI_TOOLS_SETTINGS.RAG.FILE',
      hint: 'AI_TOOLS_SETTINGS.RAG.FILE_HINT',
      accept:
        '.pdf,.doc,.docx,.pptx,.xlsx,.odt,.txt,.md,.markdown,.csv,.json,.xml,.yaml,.yml,.log,.html,.htm,.mp3,.wav,.m4a,.aac,.ogg,.flac,.mp4,.m4v,.mov,.webm,.avi',
      maxBytes: 10485760,
      showWhen: { key: 'source_type', in: ['file'] },
    },
    {
      key: 'content',
      type: 'textarea',
      label: 'AI_TOOLS_SETTINGS.RAG.FILE_TEXT',
      hint: 'AI_TOOLS_SETTINGS.RAG.FILE_TEXT_HINT',
      requiresRecordKey: 'editable_text',
      showWhen: { key: 'source_type', in: ['file'] },
    },
    { key: 'filename', type: 'hidden' },
    { key: 'content_type', type: 'hidden' },
    { key: 'byte_size', type: 'hidden' },
    {
      key: 'max_pages',
      type: 'number',
      label: 'AI_TOOLS_SETTINGS.RAG.MAX_PAGES',
      hint: 'AI_TOOLS_SETTINGS.RAG.MAX_PAGES_HINT',
      showWhen: { key: 'source_type', in: ['website'] },
    },
    {
      key: 'exclude',
      type: 'lines',
      label: 'AI_TOOLS_SETTINGS.RAG.EXCLUDE',
      hint: 'AI_TOOLS_SETTINGS.RAG.EXCLUDE_HINT',
      showWhen: { key: 'source_type', in: ['website'] },
    },
    {
      key: 'selector',
      type: 'text',
      label: 'AI_TOOLS_SETTINGS.RAG.SELECTOR',
      hint: 'AI_TOOLS_SETTINGS.RAG.SELECTOR_HINT',
      showWhen: { key: 'source_type', in: ['website', 'url'] },
    },
    {
      key: 'enabled',
      type: 'boolean',
      label: 'AI_TOOLS_SETTINGS.RAG.ENABLED',
      defaultValue: true,
    },
    {
      key: 'reindex_enabled',
      type: 'boolean',
      label: 'AI_TOOLS_SETTINGS.RAG.REINDEX_ENABLED',
      hint: 'AI_TOOLS_SETTINGS.RAG.REINDEX_ENABLED_HINT',
      defaultValue: true,
      showWhen: { key: 'source_type', in: ['website', 'url'] },
    },
  ],
};

export const serializeJson = value => JSON.stringify(value, null, 2);
