<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { n8nHubConfigsAPI } from 'dashboard/api/n8nSettings';
import Button from 'dashboard/components-next/button/Button.vue';

const emit = defineEmits(['saved']);
const SETTING = 'spokeAllowedHosts';
const { t } = useI18n();

const rows = ref([]);
const hostsText = ref('');
const invalidMessage = ref('');
const isLoading = ref(false);
const isSaving = ref(false);

const findRow = () =>
  rows.value.find(row => row.name === SETTING && row.config_type === 'setting');

const readHosts = row => {
  const config = row?.value ?? row?.default_value;
  const value = config?.value;
  if (Array.isArray(value)) return value;
  if (typeof value === 'string') return value.split(',');
  return [];
};

const normalizeHost = value => {
  let host = String(value || '')
    .trim()
    .toLowerCase();
  if (!host) return '';

  if (host.includes('://')) {
    try {
      host = new URL(host).hostname;
    } catch {
      return '';
    }
  } else {
    host = host.split('/')[0].split('?')[0].split('#')[0];
  }

  host = host.replace(/:\d+$/, '').replace(/\.$/, '');
  return /^[a-z0-9][a-z0-9._-]*$/.test(host) ? host : '';
};

const parseHosts = value => {
  const hosts = [];
  const invalid = [];
  String(value || '')
    .split(/[\n,]+/)
    .map(host => host.trim())
    .filter(Boolean)
    .forEach(entry => {
      const host = normalizeHost(entry);
      if (!host) {
        invalid.push(entry);
      } else if (!hosts.includes(host)) {
        hosts.push(host);
      }
    });
  return { hosts, invalid };
};

const hostCount = computed(() => parseHosts(hostsText.value).hosts.length);

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await n8nHubConfigsAPI.get();
    rows.value = data || [];
    hostsText.value = readHosts(findRow()).join('\n');
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.ERROR')
    );
  } finally {
    isLoading.value = false;
  }
};

const save = async () => {
  const { hosts, invalid } = parseHosts(hostsText.value);
  invalidMessage.value = invalid.length
    ? t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.INVALID')
    : '';
  if (invalid.length) return;

  isSaving.value = true;
  const setting = { name: SETTING, type: 'setting', value: hosts };
  const body = {
    name: SETTING,
    config_type: 'setting',
    description:
      'Trusted hostnames allowed by API spokes. Allowlisted hosts bypass the private-network SSRF check.',
    value: setting,
    default_value: setting,
    is_active: true,
  };

  try {
    const row = findRow();
    if (row) {
      await n8nHubConfigsAPI.update(row.id, { n8n_hub_config: body });
    } else {
      await n8nHubConfigsAPI.create({ n8n_hub_config: body });
    }
    await load();
    emit('saved');
    useAlert(t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.SAVED'));
  } catch (error) {
    useAlert(
      error?.response?.data?.error ||
        t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.ERROR')
    );
  } finally {
    isSaving.value = false;
  }
};

onMounted(load);
</script>

<template>
  <div class="p-4 mb-4 border rounded-xl border-n-weak">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <p class="mb-1 text-sm font-medium text-n-slate-12">
          {{ t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.TITLE') }}
        </p>
        <p class="mb-0 text-xs text-n-slate-11">
          {{ t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        size="sm"
        :label="t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.SAVE')"
        :is-loading="isSaving"
        :disabled="isSaving || isLoading"
        @click="save"
      />
    </div>
    <label class="flex flex-col gap-1 mt-3 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.LABEL', { count: hostCount }) }}
      <textarea
        v-model="hostsText"
        rows="5"
        class="w-full px-3 py-2 font-mono text-sm rounded-lg resize-y outline outline-1 outline-n-weak bg-n-alpha-black2 text-n-slate-12"
        :placeholder="t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.PLACEHOLDER')"
        :disabled="isLoading || isSaving"
      />
    </label>
    <p class="mt-2 mb-0 text-xs text-n-slate-11">
      {{ t('N8N_SETTINGS.SPOKE_ALLOWED_HOSTS.HINT') }}
    </p>
    <p v-if="invalidMessage" class="mt-2 mb-0 text-xs text-n-ruby-11">
      {{ invalidMessage }}
    </p>
  </div>
</template>
