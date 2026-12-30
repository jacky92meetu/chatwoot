<script setup>
import { computed, nextTick, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAccount } from 'dashboard/composables/useAccount';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import { aiToolsAiPlaygroundAPI } from 'dashboard/api/aiToolsSettings';
import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import { generateTestPhone } from './playgroundPhone';
import { notifyAiUsageChanged } from './usageEvents';
import AiUsagePanel from './AiUsagePanel.vue';
import AiDisabledNotice from './AiDisabledNotice.vue';

const { t } = useI18n();
const { currentAccount } = useAccount();
const aiDisabled = computed(() => currentAccount.value?.ai_enabled === false);

const messages = ref([]);
const input = ref('');
const isLoading = ref(false);
const messageList = ref(null);
const pendingSpoke = ref(null);
const pendingHandoff = ref(false);

function createSessionId() {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  return `session-${Date.now()}-${Math.random().toString(36).slice(2)}`;
}

const sessionId = ref(createSessionId());
const customerPhone = ref(generateTestPhone());

const regeneratePhone = () => {
  customerPhone.value = generateTestPhone();
};

const phoneForRequest = () => {
  if (!customerPhone.value.trim()) regeneratePhone();
  return customerPhone.value.trim();
};

const canSend = computed(
  () => input.value.trim() && !isLoading.value && !aiDisabled.value
);
const examples = computed(() => [
  t('AI_TOOLS_SETTINGS.PLAYGROUND.EXAMPLE_HELLO'),
  t('AI_TOOLS_SETTINGS.PLAYGROUND.EXAMPLE_API'),
  t('AI_TOOLS_SETTINGS.PLAYGROUND.EXAMPLE_KNOWLEDGE'),
]);

const scrollToBottom = async () => {
  await nextTick();
  if (messageList.value)
    messageList.value.scrollTop = messageList.value.scrollHeight;
};

const historyPayload = () =>
  messages.value
    .filter(message => message.role === 'user' || message.role === 'assistant')
    .map(({ role, content }) => ({ role, content }));

const sendMessage = async () => {
  const text = input.value.trim();
  if (!text || isLoading.value) return;

  const history = historyPayload();
  messages.value.push({ role: 'user', content: text });
  input.value = '';
  isLoading.value = true;
  await scrollToBottom();

  try {
    const { data } = await aiToolsAiPlaygroundAPI.create({
      message: text,
      history,
      pending_spoke: pendingSpoke.value,
      pending_handoff: pendingHandoff.value,
      customer_phone: phoneForRequest(),
      session_id: sessionId.value,
    });
    pendingSpoke.value = data.pending_spoke || null;
    pendingHandoff.value = data.pending_handoff === true;
    messages.value.push({
      role: 'assistant',
      content: data.reply || t('AI_TOOLS_SETTINGS.PLAYGROUND.EMPTY_REPLY'),
      trace: { ...(data.trace || {}), latency_ms: data.latency_ms },
    });
    notifyAiUsageChanged();
  } catch (e) {
    const message =
      e?.response?.data?.error ||
      e?.message ||
      t('AI_TOOLS_SETTINGS.PLAYGROUND.ERROR');
    messages.value.push({ role: 'error', content: message });
  } finally {
    isLoading.value = false;
    await scrollToBottom();
  }
};

const clearChat = () => {
  messages.value = [];
  input.value = '';
  pendingSpoke.value = null;
  pendingHandoff.value = false;
  sessionId.value = createSessionId();
  regeneratePhone();
};
</script>

<template>
  <SettingsLayout :class="{ 'ai-disabled': aiDisabled }">
    <template #header>
      <div class="flex flex-col gap-3 w-full">
        <AiDisabledNotice />
        <BaseSettingsHeader
          :title="t('AI_TOOLS_SETTINGS.PLAYGROUND.TITLE')"
          :description="t('AI_TOOLS_SETTINGS.PLAYGROUND.DESCRIPTION')"
          :link-text="t('AI_TOOLS_SETTINGS.PLAYGROUND.LEARN_MORE')"
          feature-name="ai_playground"
        >
          <template v-if="messages.length" #actions>
            <Button
              faded
              slate
              size="sm"
              icon="i-lucide-trash-2"
              :label="t('AI_TOOLS_SETTINGS.PLAYGROUND.CLEAR')"
              @click="clearChat"
            />
          </template>
        </BaseSettingsHeader>
        <AiUsagePanel feature="playground" />
        <div class="flex items-end gap-2 w-full max-w-sm">
          <Input
            v-model="customerPhone"
            :label="t('AI_TOOLS_SETTINGS.PLAYGROUND.CUSTOMER_PHONE')"
            :message="t('AI_TOOLS_SETTINGS.PLAYGROUND.CUSTOMER_PHONE_HINT')"
            message-type="info"
            placeholder="+60123456789"
            class="flex-1 min-w-0"
          />
          <Button
            type="button"
            size="sm"
            faded
            slate
            icon="i-lucide-refresh-cw"
            :label="t('AI_TOOLS_SETTINGS.PLAYGROUND.NEW_PHONE')"
            @click="regeneratePhone"
          />
        </div>
      </div>
    </template>

    <template #body>
      <div
        class="flex flex-col h-[calc(100vh-19rem)] min-h-[30rem] overflow-hidden border rounded-xl border-n-weak"
      >
        <div ref="messageList" class="flex-1 p-4 overflow-y-auto">
          <div
            v-if="!messages.length"
            class="flex flex-col items-center justify-center h-full gap-4 text-center"
          >
            <div
              class="flex items-center justify-center w-12 h-12 rounded-full bg-n-brand/10"
            >
              <span class="i-lucide-message-circle text-n-brand" />
            </div>
            <div>
              <p class="mb-1 text-sm font-medium text-n-slate-12">
                {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.EMPTY') }}
              </p>
              <p class="max-w-md mb-0 text-xs text-n-slate-11">
                {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.HINT') }}
              </p>
            </div>
            <div class="flex flex-wrap justify-center gap-2">
              <button
                v-for="example in examples"
                :key="example"
                type="button"
                class="px-3 py-1.5 text-xs rounded-full border border-n-weak text-n-slate-11 hover:bg-n-alpha-2"
                @click="input = example"
              >
                {{ example }}
              </button>
            </div>
          </div>
          <div v-else class="flex flex-col gap-4">
            <div
              v-for="(message, index) in messages"
              :key="index"
              class="flex gap-2"
              :class="message.role === 'user' ? 'justify-end' : 'justify-start'"
            >
              <div
                v-if="message.role !== 'user'"
                class="flex items-center justify-center flex-shrink-0 w-7 h-7 rounded-full bg-n-brand/10"
              >
                <span class="i-lucide-bot text-n-brand" />
              </div>
              <div
                class="max-w-[85%] px-3 py-2 rounded-xl"
                :class="{
                  'bg-n-brand text-white': message.role === 'user',
                  'bg-n-alpha-2 text-n-ruby-11': message.role === 'error',
                  'bg-n-alpha-1 text-n-slate-12': message.role === 'assistant',
                }"
              >
                <p class="mb-0 text-sm whitespace-pre-wrap">
                  {{ message.content }}
                </p>
                <details v-if="message.trace" class="mt-2 text-xs opacity-80">
                  <summary class="cursor-pointer">
                    {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.ROUTING') }}
                  </summary>
                  <div class="grid grid-cols-1 gap-1 mt-2 sm:grid-cols-2">
                    <span>
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.INTENT')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{ message.trace.intent || '—' }}
                    </span>
                    <span>
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.ROUTE')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{ message.trace.route || '—' }}
                    </span>
                    <span>
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SOURCE')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{ message.trace.source || '—' }}
                    </span>
                    <span>
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SPOKE')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{ message.trace.spoke || '—' }}
                    </span>
                    <span v-if="message.trace.spoke_routing">
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SPOKE_ROUTING')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{ message.trace.spoke_routing }}
                    </span>
                    <span v-if="message.trace.rag_rerank">
                      RAG rerank{{
                        t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR')
                      }}
                      {{ message.trace.rag_rerank }}
                      <template v-if="message.trace.rag_rerank_candidates">
                        ({{ message.trace.rag_rerank_candidates }})
                      </template>
                    </span>
                    <span v-if="message.trace.rag_best_score !== undefined">
                      RAG confidence{{
                        t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR')
                      }}
                      score {{ message.trace.rag_best_score }}
                      <template v-if="message.trace.rag_margin !== undefined">
                        · margin {{ message.trace.rag_margin }}
                      </template>
                    </span>
                    <span v-if="message.trace.rag_query_expanded">
                      RAG query expansion{{
                        t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR')
                      }}yes
                    </span>
                    <span>
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.HANDOFF')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{
                        message.trace.handoff
                          ? t('AI_TOOLS_SETTINGS.PLAYGROUND.YES')
                          : t('AI_TOOLS_SETTINGS.PLAYGROUND.NO')
                      }}
                    </span>
                    <span>
                      {{
                        t(
                          'AI_TOOLS_SETTINGS.PLAYGROUND.CUSTOMER_PHONE_PRESENT'
                        )
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{
                        message.trace.customer_phone_present
                          ? t('AI_TOOLS_SETTINGS.PLAYGROUND.YES')
                          : t('AI_TOOLS_SETTINGS.PLAYGROUND.NO')
                      }}
                    </span>
                    <span>
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.LATENCY')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{
                        t('AI_TOOLS_SETTINGS.PLAYGROUND.MS', {
                          value: message.trace.latency_ms || '—',
                        })
                      }}
                    </span>
                    <span class="sm:col-span-2">
                      {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.RAG_SOURCES')
                      }}{{ t('AI_TOOLS_SETTINGS.PLAYGROUND.SEPARATOR') }}
                      {{
                        (message.trace.rag_source_labels?.length
                          ? message.trace.rag_source_labels
                          : message.trace.rag_sources || []
                        ).join(', ') || '—'
                      }}
                    </span>
                  </div>
                  <p
                    v-if="
                      message.trace.intent_source === 'keyword' &&
                      message.trace.route === 'rag'
                    "
                    class="mt-2 mb-0"
                  >
                    {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.KEYWORD_RAG_NOTE') }}
                  </p>
                </details>
              </div>
              <div
                v-if="message.role === 'user'"
                class="flex items-center justify-center flex-shrink-0 w-7 h-7 rounded-full bg-n-alpha-2"
              >
                <span class="i-lucide-user text-n-slate-11" />
              </div>
            </div>

            <div v-if="isLoading" class="flex gap-2">
              <div
                class="flex items-center justify-center w-7 h-7 rounded-full bg-n-brand/10"
              >
                <span class="i-lucide-bot text-n-brand" />
              </div>
              <div
                class="px-3 py-2 text-sm rounded-xl bg-n-alpha-1 text-n-slate-11"
              >
                {{ t('AI_TOOLS_SETTINGS.PLAYGROUND.THINKING') }}
              </div>
            </div>
          </div>
        </div>

        <form
          class="flex items-end gap-2 p-3 border-t border-n-weak"
          @submit.prevent="sendMessage"
        >
          <textarea
            v-model="input"
            rows="2"
            class="flex-1 min-h-10 max-h-40 px-3 py-2 text-sm rounded-lg resize-y outline outline-1 outline-n-weak bg-n-alpha-black2 text-n-slate-12"
            :placeholder="t('AI_TOOLS_SETTINGS.PLAYGROUND.PLACEHOLDER')"
            :disabled="isLoading"
            @keydown.enter.exact.prevent="sendMessage"
          />
          <Button
            type="submit"
            icon="i-lucide-send"
            :label="t('AI_TOOLS_SETTINGS.PLAYGROUND.SEND')"
            :is-loading="isLoading"
            :disabled="!canSend"
          />
        </form>
      </div>
    </template>
  </SettingsLayout>
</template>
