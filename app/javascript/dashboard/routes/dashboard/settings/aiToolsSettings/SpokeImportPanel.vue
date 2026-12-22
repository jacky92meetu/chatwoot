<script setup>
import { computed, onBeforeUnmount, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { aiToolsSpokeImportsAPI } from 'dashboard/api/aiToolsSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import { notifyAiUsageChanged } from './usageEvents';
import BulkActionBar from './BulkActionBar.vue';
import { useAiSettingsUpdates } from './useAiSettingsUpdates';
import { useBulkSelection } from './useBulkSelection';

const emit = defineEmits(['changed']);
const { t } = useI18n();
const rows = ref([]);
const { remove: removeRows, patchMany } = useAiSettingsUpdates(rows);
const { selectedIds, selectedCount, isSelected, toggle, selectAll, clear } =
  useBulkSelection();
const bulkBusy = ref(false);
const isLoading = ref(false);
const isSaving = ref(false);
const showForm = ref(false);
const isFetching = ref(false);
const syncingId = ref(null);
const editingId = ref(null);
const form = reactive({
  name: '',
  url: '',
  spec_type: 'openapi',
  is_active: true,
  auto_describe: false,
  auth_type: 'none',
  auth_name: '',
  auth_prefix: '',
  auth_body_template: '',
  auth_global_var_name: '',
  auth_token: '',
});

const isEditing = computed(() => editingId.value !== null);
const suggestedGlobalVarName = computed(() => {
  const slug = form.name
    .trim()
    .toUpperCase()
    .replace(/[^A-Z0-9]+/g, '_')
    .replace(/^_+|_+$/g, '')
    .slice(0, 70);
  return slug ? `OPENAPI_${slug}_TOKEN` : 'OPENAPI_IMPORT_TOKEN';
});
const authPlaceholder = computed(() => {
  const name = form.auth_global_var_name.trim() || suggestedGlobalVarName.value;
  return `{${name}}`;
});
const bodyTemplatePlaceholder = computed(
  () => `{"api_token":"${authPlaceholder.value}","data":{data}}`
);

const statusClass = status =>
  ({
    active: 'bg-n-teal-3 text-n-teal-11',
    pending: 'bg-n-amber-3 text-n-amber-11',
  })[status] || 'bg-n-slate-3 text-n-slate-11';

const statusLabel = status =>
  ({
    active: 'AI_TOOLS_SETTINGS.IMPORTS.STATUS.ACTIVE',
    pending: 'AI_TOOLS_SETTINGS.IMPORTS.STATUS.PENDING',
    disabled: 'AI_TOOLS_SETTINGS.IMPORTS.STATUS.DISABLED',
  })[status] || 'AI_TOOLS_SETTINGS.IMPORTS.STATUS.PENDING';

const describeProgress = ref(null);
const isDescribing = computed(() => describeProgress.value?.locked === true);
const describeLabel = computed(() =>
  t('AI_TOOLS_SETTINGS.IMPORTS.AI_PROGRESS', {
    done: describeProgress.value?.done || 0,
    total: describeProgress.value?.total || 0,
  })
);
let pollTimer = null;
let unmounted = false;
let lastDescribeDone = null;

const wait = ms =>
  new Promise(resolve => {
    pollTimer = setTimeout(resolve, ms);
  });

const fetchDescribeProgress = async () => {
  try {
    const { data } = await aiToolsSpokeImportsAPI.describeProgress();
    if (data?.done !== lastDescribeDone) {
      lastDescribeDone = data?.done;
      notifyAiUsageChanged();
    }
    describeProgress.value = data;
  } catch (error) {
    describeProgress.value = null;
  }
  return describeProgress.value;
};

// Polls the queued "Generate with AI" run until it ends; add/edit/sync stay locked meanwhile.
const waitForDescribe = async () => {
  let progress = await fetchDescribeProgress();
  while (progress?.locked && !unmounted) {
    // eslint-disable-next-line no-await-in-loop
    await wait(2000);
    // eslint-disable-next-line no-await-in-loop
    progress = await fetchDescribeProgress();
  }
  if (unmounted || !progress) return;
  if (progress.state === 'finished') {
    useAlert(
      t('AI_TOOLS_SETTINGS.IMPORTS.AI_DONE', {
        count: (progress.done || 0) - (progress.failed || 0),
        failed: progress.failed || 0,
      })
    );
  } else if (progress.state === 'stopped' || progress.state === 'failed') {
    useAlert(progress.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  }
};

onBeforeUnmount(() => {
  unmounted = true;
  clearTimeout(pollTimer);
});

const load = async ({ silent = false } = {}) => {
  if (!silent) isLoading.value = true;
  try {
    const { data } = await aiToolsSpokeImportsAPI.get();
    rows.value = data || [];
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    isLoading.value = false;
  }
};

const bulkActions = [
  { key: 'activate', label: 'AI_TOOLS_SETTINGS.ACTIVE', icon: 'i-lucide-check' },
  {
    key: 'deactivate',
    label: 'AI_TOOLS_SETTINGS.INACTIVE',
    icon: 'i-lucide-eye-off',
  },
  {
    key: 'delete',
    label: 'AI_TOOLS_SETTINGS.DELETE',
    icon: 'i-woot-bin',
    danger: true,
  },
];
const toggleAll = () => {
  if (selectedCount.value === rows.value.length) clear();
  else selectAll(rows.value.map(row => row.id));
};
const runBulk = async action => {
  if (
    action === 'delete' &&
    !window.confirm(
      t('AI_TOOLS_SETTINGS.BULK.CONFIRM_DELETE', { count: selectedCount.value })
    )
  )
    return;
  bulkBusy.value = true;
  try {
    const { data } = await aiToolsSpokeImportsAPI.bulk({
      bulk_action: action,
      ids: selectedIds.value,
    });
    if (action === 'delete') removeRows(data.ids || selectedIds.value);
    else
      patchMany(data.ids || selectedIds.value, {
        is_active: action === 'activate',
      });
    clear();
    emit('changed');
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    bulkBusy.value = false;
  }
};

const resetFields = () => {
  form.name = '';
  form.url = '';
  form.spec_type = 'openapi';
  form.is_active = true;
  form.auto_describe = false;
  form.auth_type = 'none';
  form.auth_name = '';
  form.auth_prefix = '';
  form.auth_body_template = '';
  form.auth_global_var_name = '';
  form.auth_token = '';
  editingId.value = null;
};

const resetForm = () => {
  resetFields();
  showForm.value = false;
};

const openCreateForm = () => {
  if (isDescribing.value) {
    useAlert(t('AI_TOOLS_SETTINGS.IMPORTS.AI_LOCKED'));
    return;
  }
  resetFields();
  showForm.value = true;
};

const openEdit = row => {
  if (isDescribing.value) {
    useAlert(t('AI_TOOLS_SETTINGS.IMPORTS.AI_LOCKED'));
    return;
  }
  resetFields();
  editingId.value = row.id;
  form.name = row.name || '';
  form.url = row.url || '';
  form.spec_type = row.spec_type || 'openapi';
  form.is_active = row.is_active !== false;
  form.auto_describe = !!row.auto_describe;
  form.auth_type = row.auth_type || 'none';
  form.auth_name = row.auth_name || '';
  form.auth_prefix = row.auth_prefix || '';
  form.auth_body_template = row.auth_body_template || '';
  form.auth_global_var_name = row.auth_global_var_name || '';
  showForm.value = true;
};

const fetchUrl = async () => {
  if (!form.url.trim()) return;
  isFetching.value = true;
  try {
    const { data } = await aiToolsSpokeImportsAPI.preview(form.url.trim());
    form.spec_type = data.spec_type || form.spec_type;
    if (!form.name.trim() && data.title) form.name = data.title;
    const { auth } = data;
    if (auth) {
      form.auth_type = auth.auth_type;
      form.auth_name = auth.auth_name;
      form.auth_prefix = auth.auth_prefix;
    }
    useAlert(
      t('AI_TOOLS_SETTINGS.IMPORTS.FETCHED', {
        count: data.operation_count,
        auth: t(
          auth
            ? 'AI_TOOLS_SETTINGS.IMPORTS.FETCHED_AUTH'
            : 'AI_TOOLS_SETTINGS.IMPORTS.FETCHED_NO_AUTH'
        ),
      })
    );
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    isFetching.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  const wasEditing = isEditing.value;
  const payload = {
    name: form.name.trim(),
    url: form.url.trim(),
    spec_type: form.spec_type,
    is_active: form.is_active,
    auto_describe: form.auto_describe,
    auth_type: form.auth_type,
    auth_name: form.auth_name.trim(),
    auth_prefix: form.auth_prefix.trim(),
    auth_body_template: form.auth_body_template,
    auth_global_var_name: form.auth_global_var_name.trim(),
  };
  if (form.auth_token) payload.auth_token = form.auth_token;

  try {
    let saved;
    if (isEditing.value) {
      ({ data: saved } = await aiToolsSpokeImportsAPI.update(editingId.value, {
        ai_tools_spoke_import: payload,
      }));
    } else {
      ({ data: saved } = await aiToolsSpokeImportsAPI.create({
        ai_tools_spoke_import: payload,
      }));
    }
    resetForm();
    if (
      saved?.is_active &&
      (!wasEditing || !saved.last_synced_at || saved.auto_describe)
    ) {
      // eslint-disable-next-line no-use-before-define
      await sync(saved);
      return;
    }
    await load({ silent: true });
    emit('changed');
    useAlert(
      t(
        wasEditing
          ? 'AI_TOOLS_SETTINGS.IMPORTS.UPDATED'
          : 'AI_TOOLS_SETTINGS.IMPORTS.CREATED'
      )
    );
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    isSaving.value = false;
  }
};

const togglingId = ref(null);

const toggleActive = async row => {
  togglingId.value = row.id;
  try {
    const { data } = await aiToolsSpokeImportsAPI.update(row.id, {
      ai_tools_spoke_import: { is_active: !row.is_active },
    });
    if (data?.is_active && !data.last_synced_at) {
      // eslint-disable-next-line no-use-before-define
      await sync(data);
      return;
    }
    await load({ silent: true });
    emit('changed');
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  } finally {
    togglingId.value = null;
  }
};

const sync = async row => {
  syncingId.value = row.id;
  try {
    const { data } = await aiToolsSpokeImportsAPI.sync(row.id);
    useAlert(
      t('AI_TOOLS_SETTINGS.IMPORTS.SYNCED', {
        created: data.created,
        updated: data.updated,
        deactivated: data.deactivated,
      })
    );
    await load({ silent: true });
    emit('changed');
    if (data.describing) {
      describeProgress.value = {
        locked: true,
        done: 0,
        total: data.spoke_count,
      };
      await waitForDescribe();
      await load({ silent: true });
      emit('changed');
    }
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
    await load({ silent: true });
  } finally {
    syncingId.value = null;
  }
};

const remove = async row => {
  // eslint-disable-next-line no-alert
  if (
    !window.confirm(
      t('AI_TOOLS_SETTINGS.IMPORTS.DELETE_CONFIRM', { name: row.name })
    )
  )
    return;
  try {
    await aiToolsSpokeImportsAPI.delete(row.id);
    await load({ silent: true });
    emit('changed');
  } catch (error) {
    useAlert(error?.response?.data?.error || t('AI_TOOLS_SETTINGS.API.ERROR'));
  }
};

defineExpose({
  openForm: openCreateForm,
});

onMounted(async () => {
  await load({ silent: true });
  if ((await fetchDescribeProgress())?.locked) {
    await waitForDescribe();
    await load({ silent: true });
    emit('changed');
  }
});
</script>

<template>
  <div>
    <div v-if="rows.length" class="p-4 mb-4 border rounded-xl border-n-weak">
      <BulkActionBar
        :count="selectedCount"
        :actions="bulkActions"
        :busy="bulkBusy"
        @action="runBulk"
        @clear="clear"
      />
      <label class="flex items-center gap-2 mb-3 text-xs text-n-slate-11">
        <input
          type="checkbox"
          :checked="selectedCount === rows.length && rows.length > 0"
          @change="toggleAll"
        />
        {{ t('AI_TOOLS_SETTINGS.BULK.SELECT_ALL', { count: rows.length }) }}
      </label>
      <p v-if="isDescribing" class="mt-0 mb-3 text-sm text-n-slate-11">
        {{ describeLabel }}
      </p>
      <ul class="flex flex-col gap-2 pl-0 mb-0 list-none">
        <li
          v-for="row in rows"
          :key="row.id"
          class="flex flex-wrap items-center justify-between gap-3 p-3 text-sm rounded-lg bg-n-alpha-1"
        >
          <input
            type="checkbox"
            :checked="isSelected(row.id)"
            @change="toggle(row.id)"
          />
          <div class="min-w-0">
            <p class="mb-1 font-medium text-n-slate-12">
              {{ row.name }}
              <span
                class="px-1.5 py-0.5 text-xs rounded bg-n-alpha-2 text-n-slate-11"
              >
                {{ row.spec_type }}
              </span>
              <button
                v-tooltip.top="t('AI_TOOLS_SETTINGS.TOGGLE_HINT')"
                type="button"
                class="px-1.5 py-0.5 text-xs rounded cursor-pointer hover:opacity-80 disabled:opacity-50"
                :class="statusClass(row.status)"
                :disabled="togglingId === row.id || isDescribing"
                @click="toggleActive(row)"
              >
                {{ t(statusLabel(row.status)) }}
              </button>
              <span
                v-if="row.auth_type && row.auth_type !== 'none'"
                class="px-1.5 py-0.5 text-xs rounded bg-n-alpha-2 text-n-slate-11"
              >
                {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_CONFIGURED') }}
              </span>
            </p>
            <p class="mb-1 text-xs break-all text-n-slate-11">{{ row.url }}</p>
            <p class="mb-0 text-xs text-n-slate-11">
              {{
                t('AI_TOOLS_SETTINGS.IMPORTS.API_COUNT', { count: row.spoke_count })
              }}
              {{ t('AI_TOOLS_SETTINGS.IMPORTS.SEPARATOR') }}
              {{
                row.last_synced_at
                  ? new Date(row.last_synced_at).toLocaleString()
                  : t('AI_TOOLS_SETTINGS.IMPORTS.NEVER')
              }}
            </p>
            <p v-if="row.last_error" class="mt-1 mb-0 text-xs text-n-ruby-11">
              {{ row.last_error }}
            </p>
          </div>
          <div class="flex gap-2">
            <Button
              size="sm"
              faded
              slate
              icon="i-lucide-pencil"
              :label="t('AI_TOOLS_SETTINGS.IMPORTS.EDIT')"
              :disabled="isDescribing"
              @click="openEdit(row)"
            />
            <Button
              size="sm"
              icon="i-lucide-refresh-cw"
              :label="t('AI_TOOLS_SETTINGS.IMPORTS.SYNC')"
              :is-loading="syncingId === row.id"
              :disabled="syncingId === row.id || isDescribing"
              @click="sync(row)"
            />
            <Button
              size="sm"
              faded
              ruby
              icon="i-woot-bin"
              :label="t('AI_TOOLS_SETTINGS.DELETE')"
              :disabled="isDescribing"
              @click="remove(row)"
            />
          </div>
        </li>
      </ul>
    </div>
    <woot-modal v-model:show="showForm" contained :on-close="resetForm">
      <form
        class="grid grid-cols-1 gap-3 px-8 pb-8 md:grid-cols-2"
        @submit.prevent="save"
      >
        <woot-modal-header
          class="md:col-span-2 !px-0"
          :header-title="
            t(
              isEditing
                ? 'AI_TOOLS_SETTINGS.IMPORTS.EDIT'
                : 'AI_TOOLS_SETTINGS.IMPORTS.ADD'
            )
          "
          :header-content="t('AI_TOOLS_SETTINGS.IMPORTS.DESCRIPTION')"
        />
        <Input v-model="form.name" :label="t('AI_TOOLS_SETTINGS.FIELDS.NAME')" />
        <label class="flex flex-col gap-1 text-xs text-n-slate-11">
          {{ t('AI_TOOLS_SETTINGS.IMPORTS.TYPE') }}
          <div class="relative">
            <select
              v-model="form.spec_type"
              class="w-full pl-3 py-2 pr-9 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            >
              <option value="openapi">
                {{ t('AI_TOOLS_SETTINGS.IMPORTS.OPENAPI3') }}
              </option>
              <option value="swagger">
                {{ t('AI_TOOLS_SETTINGS.IMPORTS.SWAGGER2') }}
              </option>
            </select>
          </div>
        </label>
        <div class="flex items-end gap-2 md:col-span-2">
          <Input
            v-model="form.url"
            class="flex-1 min-w-0"
            :label="t('AI_TOOLS_SETTINGS.IMPORTS.URL')"
            placeholder="https://api.example.com/openapi.json"
          />
          <Button
            type="button"
            size="sm"
            faded
            icon="i-lucide-download"
            :label="t('AI_TOOLS_SETTINGS.IMPORTS.FETCH')"
            :is-loading="isFetching"
            :disabled="isFetching || !form.url.trim()"
            @click="fetchUrl"
          />
        </div>
        <div class="flex items-center justify-between gap-4 md:col-span-2">
          <p class="mb-0 text-sm font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.FIELDS.IS_ACTIVE') }}
          </p>
          <Switch v-model="form.is_active" />
        </div>
        <label
          class="flex items-center gap-2 text-sm md:col-span-2 text-n-slate-12"
        >
          <input v-model="form.auto_describe" type="checkbox" class="!mb-0" />
          {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTO_DESCRIBE') }}
        </label>
        <section
          class="flex flex-col gap-3 p-3 border rounded-lg border-n-weak md:col-span-2"
        >
          <h3 class="mb-0 text-sm font-medium text-n-slate-12">
            {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH') }}
          </h3>
          <label class="flex flex-col gap-1 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_TYPE') }}
            <div class="relative">
              <select
                v-model="form.auth_type"
                class="w-full pl-3 py-2 pr-9 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
              >
                <option value="none">
                  {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_NONE') }}
                </option>
                <option value="header">
                  {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_HEADER') }}
                </option>
                <option value="query">
                  {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_QUERY') }}
                </option>
                <option value="body">
                  {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_BODY') }}
                </option>
              </select>
            </div>
          </label>
          <p class="mb-0 text-xs text-n-slate-11">
            {{ t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_AUTO_HINT') }}
          </p>
          <div
            v-if="form.auth_type !== 'none'"
            class="grid grid-cols-1 gap-3 md:grid-cols-2"
          >
            <Input
              v-if="form.auth_type !== 'body'"
              v-model="form.auth_name"
              :label="t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_NAME')"
              :placeholder="t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_NAME_PLACEHOLDER')"
            />
            <Input
              v-if="form.auth_type === 'header'"
              v-model="form.auth_prefix"
              :label="t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_PREFIX')"
              :placeholder="t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_PREFIX_PLACEHOLDER')"
              :message="t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_PREFIX_HINT')"
            />
            <Input
              v-model="form.auth_token"
              type="password"
              :label="t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_TOKEN')"
              :message="
                isEditing
                  ? t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_TOKEN_EDIT_HINT')
                  : t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_TOKEN_HINT')
              "
            />
            <TextArea
              v-if="form.auth_type === 'body'"
              v-model="form.auth_body_template"
              class="md:col-span-2"
              :label="t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_BODY_TEMPLATE')"
              :placeholder="bodyTemplatePlaceholder"
              :message="
                t('AI_TOOLS_SETTINGS.IMPORTS.AUTH_BODY_HINT', {
                  variable: authPlaceholder,
                  data: '{data}',
                })
              "
              auto-height
              min-height="4rem"
              max-height="12rem"
              custom-text-area-class="font-mono"
            />
          </div>
        </section>
        <div class="flex items-end justify-end gap-2 md:col-span-2">
          <Button
            type="button"
            faded
            slate
            size="sm"
            :label="t('AI_TOOLS_SETTINGS.FORM.CANCEL')"
            @click="resetForm"
          />
          <Button
            type="submit"
            size="sm"
            :is-loading="isSaving"
            :label="
              isEditing
                ? t('AI_TOOLS_SETTINGS.IMPORTS.UPDATE')
                : t('AI_TOOLS_SETTINGS.IMPORTS.SAVE')
            "
          />
        </div>
      </form>
    </woot-modal>
  </div>
</template>
