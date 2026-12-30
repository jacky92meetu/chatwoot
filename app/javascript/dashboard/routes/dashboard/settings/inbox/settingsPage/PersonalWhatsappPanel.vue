<script setup>
import { computed, onBeforeUnmount, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import SettingsToggleSection from 'dashboard/components-next/Settings/SettingsToggleSection.vue';
import WhatsappChannelAPI from 'dashboard/api/channel/whatsappChannel';
import { useAlert } from 'dashboard/composables';
import { whatsappHealthState } from 'dashboard/helper/inbox';
import WhatsappConnectionStatus from 'dashboard/routes/dashboard/settings/inbox/components/WhatsappConnectionStatus.vue';

const props = defineProps({
  inbox: { type: Object, required: true },
});

const { t } = useI18n();
const isAvailable = ref(false);
const isLoading = ref(true);
const isRefreshing = ref(false);
const connection = ref(null);
const qr = ref(null);
const error = ref('');
let pollTimer = null;

const qrSrc = computed(() => {
  const value = qr.value?.base64;
  if (!value) return '';
  return value.startsWith('data:') ? value : `data:image/png;base64,${value}`;
});

const connectionStatus = computed(
  () => connection.value?.status || qr.value?.status || ''
);
const connectionState = computed(() =>
  whatsappHealthState(connectionStatus.value)
);
const connectionHealth = computed(() => ({
  state: connectionState.value,
  needs_attention: connectionState.value !== 'connected',
  last_checked_at: connection.value?.updated_at || null,
}));
const isDisconnected = computed(() => connectionState.value === 'disconnected');
const refreshLabel = computed(() =>
  isDisconnected.value
    ? t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.RECONNECT')
    : t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.REFRESH')
);
const recentEvents = computed(() => connection.value?.recent_events || []);
const lastChecked = computed(() => connection.value?.updated_at);

const formatDate = value => (value ? new Date(value).toLocaleString() : '');

const eventLabel = event => {
  const labels = {
    created: t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.EVENT_CREATED'),
    status_changed: t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.EVENT_STATUS_CHANGED'),
    destroyed: t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.EVENT_DESTROYED'),
  };
  return (
    labels[event.event] || t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.EVENT_UNKNOWN')
  );
};

const applyConnection = data => {
  connection.value = data.connection || connection.value;
  qr.value = data.qr || null;
};

const errorMessage = e =>
  e?.response?.data?.error ||
  e?.message ||
  t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.ERROR');

async function loadConnection() {
  try {
    const { data } =
      await WhatsappChannelAPI.getLocalWhatsappConnectionForInbox(
        props.inbox.id
      );
    applyConnection(data);
    isAvailable.value = true;
  } catch (e) {
    if (e?.response?.status !== 404) error.value = errorMessage(e);
  } finally {
    isLoading.value = false;
    clearTimeout(pollTimer);
    if (connectionState.value === 'connecting') {
      pollTimer = setTimeout(loadConnection, 3000);
    }
  }
}

const refreshConnection = async () => {
  if (!connection.value || isRefreshing.value) return;

  isRefreshing.value = true;
  error.value = '';
  try {
    const { data } = connection.value?.id
      ? await WhatsappChannelAPI.reconnectLocalWhatsapp(connection.value.id)
      : await WhatsappChannelAPI.reconnectLocalWhatsappForInbox(props.inbox.id);
    applyConnection(data);
  } catch (e) {
    error.value = errorMessage(e);
  } finally {
    isRefreshing.value = false;
  }
};

const disconnectConnection = async () => {
  if (!connection.value?.id) return;
  if (
    !window.confirm(t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.DISCONNECT_CONFIRM'))
  ) {
    return;
  }

  isLoading.value = true;
  try {
    const { data } = await WhatsappChannelAPI.disconnectLocalWhatsapp(
      connection.value.id
    );
    applyConnection(data);
    useAlert(t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.DISCONNECTED'));
  } catch (e) {
    error.value = errorMessage(e);
  } finally {
    isLoading.value = false;
  }
};

onMounted(loadConnection);
onBeforeUnmount(() => clearTimeout(pollTimer));
</script>

<template>
  <SettingsToggleSection
    v-if="isAvailable"
    hide-toggle
    :header="t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.TITLE')"
    :description="t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.SETTINGS_DESCRIPTION')"
  >
    <template #editor>
      <div class="flex flex-col w-full gap-4">
        <div class="flex items-center gap-2 text-sm text-n-slate-11">
          <span>{{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.STATUS') }}:</span>
          <WhatsappConnectionStatus :health="connectionHealth" />
        </div>

        <p v-if="connection?.phone_number" class="mb-0 text-sm text-n-slate-11">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.PHONE_NUMBER_DETECTED') }}:
          <strong class="text-n-slate-12">{{ connection.phone_number }}</strong>
        </p>
        <p v-else class="mb-0 text-sm text-n-slate-11">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.PHONE_NUMBER_PENDING') }}
        </p>
        <p v-if="lastChecked" class="mb-0 text-sm text-n-slate-11">
          {{
            t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.LAST_CHECKED', {
              time: formatDate(lastChecked),
            })
          }}
        </p>

        <div v-if="recentEvents.length" class="flex flex-col gap-2">
          <p class="mb-0 text-sm font-medium text-n-slate-12">
            {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.HISTORY') }}
          </p>
          <ul
            class="flex flex-col gap-1 pl-0 mb-0 text-sm list-none text-n-slate-11"
          >
            <li
              v-for="event in recentEvents"
              :key="`${event.id}-${event.created_at}`"
              class="flex items-start gap-2"
            >
              <span
                class="w-1.5 h-1.5 mt-1.5 rounded-full bg-n-slate-11 flex-shrink-0"
              />
              <span>
                {{ eventLabel(event) }} ·
                {{ formatDate(event.created_at) }}
              </span>
            </li>
          </ul>
        </div>

        <div
          v-if="qrSrc"
          class="flex items-center justify-center p-4 bg-white rounded-xl"
        >
          <img :src="qrSrc" alt="WhatsApp QR code" class="w-56 h-56" />
        </div>
        <p v-else class="mb-0 text-sm text-n-amber-11">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.NO_QR') }}
        </p>

        <p v-if="qr?.pairingCode" class="mb-0 text-sm text-n-slate-11">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.PAIRING_CODE') }}:
          <strong class="text-n-slate-12">{{ qr.pairingCode }}</strong>
        </p>

        <p v-if="error" class="mb-0 text-sm text-n-ruby-11">{{ error }}</p>

        <div class="flex flex-wrap gap-2">
          <Button
            faded
            slate
            :label="refreshLabel"
            :is-loading="isRefreshing"
            :disabled="isRefreshing"
            @click="refreshConnection"
          />
          <Button
            ruby
            faded
            :label="t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.DISCONNECT')"
            :is-loading="isLoading"
            :disabled="isLoading || !connection?.id"
            @click="disconnectConnection"
          />
        </div>
      </div>
    </template>
  </SettingsToggleSection>
</template>
