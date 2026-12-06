<script setup>
import { onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nSpokeImportsAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';

const emit = defineEmits(['changed']);
const { t } = useI18n();
const rows = ref([]);
const isLoading = ref(false);
const isSaving = ref(false);
const showForm = ref(false);
const syncingId = ref(null);
const form = reactive({
  name: '',
  url: '',
  spec_type: 'openapi',
  is_active: true,
});

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nSpokeImportsAPI.get();
    rows.value = data || [];
  } catch (error) {
    useAlert(error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR'));
  } finally {
    isLoading.value = false;
  }
};

const resetForm = () => {
  form.name = '';
  form.url = '';
  form.spec_type = 'openapi';
  form.is_active = true;
  showForm.value = false;
};

const create = async () => {
  isSaving.value = true;
  try {
    await n8nSpokeImportsAPI.create({
      n8n_spoke_import: { ...form },
    });
    resetForm();
    await load();
    emit('changed');
    useAlert(t('N8N_SETTINGS.IMPORTS.CREATED'));
  } catch (error) {
    useAlert(error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR'));
  } finally {
    isSaving.value = false;
  }
};

const sync = async row => {
  syncingId.value = row.id;
  try {
    const { data } = await n8nSpokeImportsAPI.sync(row.id);
    useAlert(
      t('N8N_SETTINGS.IMPORTS.SYNCED', {
        created: data.created,
        updated: data.updated,
        deactivated: data.deactivated,
      })
    );
    await load();
    emit('changed');
  } catch (error) {
    useAlert(error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR'));
    await load();
  } finally {
    syncingId.value = null;
  }
};

const remove = async row => {
  // eslint-disable-next-line no-alert
  if (
    !window.confirm(
      t('N8N_SETTINGS.IMPORTS.DELETE_CONFIRM', { name: row.name })
    )
  )
    return;
  try {
    await n8nSpokeImportsAPI.delete(row.id);
    await load();
    emit('changed');
  } catch (error) {
    useAlert(error?.response?.data?.error || t('N8N_SETTINGS.API.ERROR'));
  }
};

onMounted(load);
</script>

<template>
  <div class="p-4 mb-4 border rounded-xl border-n-weak">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <p class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('N8N_SETTINGS.IMPORTS.TITLE') }}
        </p>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.IMPORTS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        icon="i-lucide-plus"
        :label="t('N8N_SETTINGS.IMPORTS.ADD')"
        @click="showForm = !showForm"
      />
    </div>

    <form
      v-if="showForm"
      class="grid grid-cols-1 gap-3 p-3 mt-3 border rounded-lg md:grid-cols-2 border-n-weak"
      @submit.prevent="create"
    >
      <Input v-model="form.name" :label="t('N8N_SETTINGS.FIELDS.NAME')" />
      <Input
        v-model="form.url"
        :label="t('N8N_SETTINGS.IMPORTS.URL')"
        placeholder="https://api.example.com/openapi.json"
      />
      <label class="flex flex-col gap-1 text-xs text-n-slate-11">
        {{ t('N8N_SETTINGS.IMPORTS.TYPE') }}
        <div class="relative">
          <select
            v-model="form.spec_type"
            class="appearance-none bg-none w-full pl-3 py-2 pr-9 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
          >
            <option value="openapi">OpenAPI 3</option>
            <option value="swagger">Swagger 2</option>
          </select>
          <span
            class="absolute inset-y-0 my-auto pointer-events-none right-3 i-lucide-chevron-down size-4 text-n-slate-11"
          />
        </div>
      </label>
      <div class="flex items-end justify-end gap-2">
        <Button
          type="button"
          faded
          slate
          size="sm"
          :label="t('N8N_SETTINGS.FORM.CANCEL')"
          @click="resetForm"
        />
        <Button
          type="submit"
          size="sm"
          :is-loading="isSaving"
          :label="t('N8N_SETTINGS.IMPORTS.SAVE')"
        />
      </div>
    </form>

    <p
      v-if="!isLoading && !rows.length"
      class="mt-3 mb-0 text-xs text-n-slate-11"
    >
      {{ t('N8N_SETTINGS.IMPORTS.EMPTY') }}
    </p>
    <ul v-else class="flex flex-col gap-2 pl-0 mt-3 mb-0 list-none">
      <li
        v-for="row in rows"
        :key="row.id"
        class="flex flex-wrap items-center justify-between gap-3 p-3 text-sm rounded-lg bg-n-alpha-1"
      >
        <div class="min-w-0">
          <p class="mb-1 font-medium text-n-slate-12">
            {{ row.name }}
            <span
              class="px-1.5 py-0.5 text-xs rounded bg-n-alpha-2 text-n-slate-11"
            >
              {{ row.spec_type }}
            </span>
          </p>
          <p class="mb-1 text-xs break-all text-n-slate-11">{{ row.url }}</p>
          <p class="mb-0 text-xs text-n-slate-11">
            {{ row.spoke_count }} APIs ·
            {{
              row.last_synced_at
                ? new Date(row.last_synced_at).toLocaleString()
                : t('N8N_SETTINGS.IMPORTS.NEVER')
            }}
          </p>
          <p v-if="row.last_error" class="mt-1 mb-0 text-xs text-n-ruby-11">
            {{ row.last_error }}
          </p>
        </div>
        <div class="flex gap-2">
          <Button
            size="sm"
            icon="i-lucide-refresh-cw"
            :label="t('N8N_SETTINGS.IMPORTS.SYNC')"
            :is-loading="syncingId === row.id"
            :disabled="syncingId === row.id"
            @click="sync(row)"
          />
          <Button
            size="sm"
            faded
            ruby
            icon="i-woot-bin"
            :label="t('N8N_SETTINGS.DELETE')"
            @click="remove(row)"
          />
        </div>
      </li>
    </ul>
  </div>
</template>
