<script setup>
import { computed, onBeforeUnmount, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import Button from 'dashboard/components-next/button/Button.vue';
import WhatsappChannelAPI from 'dashboard/api/channel/whatsappChannel';
import { parseAPIErrorResponse } from 'dashboard/store/utils/api';
import { whatsappHealthState } from 'dashboard/helper/inbox';
import WhatsappConnectionStatus from 'dashboard/routes/dashboard/settings/inbox/components/WhatsappConnectionStatus.vue';

const { t } = useI18n();
const router = useRouter();

const label = ref('');
const phoneNumber = ref('');
const connection = ref(null);
const qr = ref(null);
const isLoading = ref(false);
const isRefreshing = ref(false);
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

const applyConnection = data => {
  connection.value = data.connection || connection.value;
  qr.value = data.qr || null;
};

const errorMessage = e =>
  parseAPIErrorResponse(e) ||
  e?.response?.data?.error ||
  e?.message ||
  t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.ERROR');

const createConnection = async () => {
  if (!label.value.trim() || isLoading.value) return;

  isLoading.value = true;
  error.value = '';
  try {
    const { data } = await WhatsappChannelAPI.connectLocalWhatsapp({
      label: label.value.trim(),
      phone_number: phoneNumber.value.trim() || null,
    });
    applyConnection(data);
  } catch (e) {
    error.value = errorMessage(e);
  } finally {
    isLoading.value = false;
    clearTimeout(pollTimer);
    if (connectionState.value === 'connecting') {
      // eslint-disable-next-line no-use-before-define
      pollTimer = setTimeout(refreshConnection, 3000);
    }
  }
};

const refreshConnection = async () => {
  if (!connection.value?.id || isRefreshing.value) return;

  isRefreshing.value = true;
  error.value = '';
  try {
    const { data } = await WhatsappChannelAPI.reconnectLocalWhatsapp(
      connection.value.id
    );
    applyConnection(data);
  } catch (e) {
    error.value = errorMessage(e);
  } finally {
    isRefreshing.value = false;
    clearTimeout(pollTimer);
    if (connectionState.value === 'connecting') {
      pollTimer = setTimeout(refreshConnection, 3000);
    }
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
  } catch (e) {
    error.value = errorMessage(e);
  } finally {
    isLoading.value = false;
    clearTimeout(pollTimer);
  }
};

const continueToInbox = () => {
  const inboxId = connection.value?.inbox_id || connection.value?.inbox?.id;
  if (!inboxId) return;

  router.replace({
    name: 'settings_inboxes_add_agents',
    params: { page: 'new', inbox_id: inboxId },
  });
};

onBeforeUnmount(() => clearTimeout(pollTimer));
</script>

<template>
  <div class="flex flex-col w-full gap-4">
    <div v-if="!connection">
      <h3 class="mb-2 text-base font-medium text-n-slate-12">
        {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.TITLE') }}
      </h3>
      <p class="mb-6 text-sm leading-relaxed text-n-slate-11">
        {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.DESCRIPTION') }}
      </p>

      <form class="flex flex-col gap-4" @submit.prevent="createConnection">
        <label class="flex flex-col gap-1 text-sm text-n-slate-12">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.INBOX_NAME') }}
          <input
            v-model="label"
            type="text"
            required
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            :placeholder="
              t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.INBOX_NAME_PLACEHOLDER')
            "
          />
        </label>

        <label class="flex flex-col gap-1 text-sm text-n-slate-12">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.PHONE_NUMBER') }}
          <input
            v-model="phoneNumber"
            type="tel"
            class="px-3 py-2 text-sm rounded-lg outline outline-1 outline-n-weak bg-n-alpha-black2"
            :placeholder="
              t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.PHONE_NUMBER_PLACEHOLDER')
            "
          />
          <span class="text-xs text-n-slate-11">
            {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.PHONE_NUMBER_HINT') }}
          </span>
        </label>

        <p v-if="error" class="mb-0 text-sm text-n-ruby-11">{{ error }}</p>

        <div>
          <Button
            type="submit"
            :label="t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.CREATE')"
            :is-loading="isLoading"
            :disabled="!label.trim() || isLoading"
          />
        </div>
      </form>
    </div>
    <div v-else class="flex flex-col gap-4">
      <div>
        <h3 class="mb-2 text-base font-medium text-n-slate-12">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.QR_TITLE') }}
        </h3>
        <p class="mb-0 text-sm leading-relaxed text-n-slate-11">
          {{ t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.QR_HINT') }}
        </p>
      </div>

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

      <div
        v-if="qrSrc"
        class="flex items-center justify-center p-4 bg-white rounded-xl"
      >
        <img :src="qrSrc" alt="WhatsApp QR code" class="w-64 h-64" />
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
          solid
          blue
          :label="t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.CONTINUE')"
          @click="continueToInbox"
        />
        <Button
          ruby
          faded
          :label="t('INBOX_MGMT.ADD.WHATSAPP.EVOLUTION.DISCONNECT')"
          :is-loading="isLoading"
          :disabled="isLoading"
          @click="disconnectConnection"
        />
      </div>
    </div>
  </div>
</template>
