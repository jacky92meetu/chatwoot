<script setup>
import { reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';

import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import { aiToolsAiGapFaqEntriesAPI } from 'dashboard/api/aiToolsSettings';

const props = defineProps({
  show: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['update:show', 'changed']);
const { t } = useI18n();

const entries = ref([]);
const isLoading = ref(false);
const isSaving = ref(false);
const deletingId = ref(null);
const showEditor = ref(false);
const editingEntry = ref(null);
const form = reactive({ question: '', answer: '' });

const apiError = error =>
  error?.response?.data?.error ||
  error?.response?.data?.message ||
  t('AI_TOOLS_SETTINGS.API.ERROR');

const load = async () => {
  isLoading.value = true;
  try {
    const { data } = await aiToolsAiGapFaqEntriesAPI.get();
    entries.value = data || [];
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isLoading.value = false;
  }
};

const resetEditor = () => {
  showEditor.value = false;
  editingEntry.value = null;
  form.question = '';
  form.answer = '';
};

const close = () => {
  resetEditor();
  emit('update:show', false);
};

const openCreate = () => {
  editingEntry.value = null;
  form.question = '';
  form.answer = '';
  showEditor.value = true;
};

const openEdit = entry => {
  editingEntry.value = entry;
  form.question = entry.question;
  form.answer = entry.answer;
  showEditor.value = true;
};

const save = async () => {
  if (!form.question.trim() || !form.answer.trim() || isSaving.value) return;
  isSaving.value = true;
  try {
    const payload = { question: form.question, answer: form.answer };
    if (editingEntry.value) {
      await aiToolsAiGapFaqEntriesAPI.update(editingEntry.value.id, payload);
    } else {
      await aiToolsAiGapFaqEntriesAPI.create(payload);
    }
    useAlert(t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.SAVED'));
    resetEditor();
    await load();
    emit('changed');
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    isSaving.value = false;
  }
};

const remove = async entry => {
  if (!window.confirm(t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.DELETE_CONFIRM'))) return;
  deletingId.value = entry.id;
  try {
    await aiToolsAiGapFaqEntriesAPI.delete(entry.id);
    useAlert(t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.DELETED'));
    await load();
    emit('changed');
  } catch (error) {
    useAlert(apiError(error));
  } finally {
    deletingId.value = null;
  }
};

const originLabel = origin => {
  if (origin === 'ai') return t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ORIGINS.ai');
  if (origin === 'agent') {
    return t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ORIGINS.agent');
  }
  return t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ORIGINS.manual');
};

watch(
  () => props.show,
  visible => {
    if (visible) {
      resetEditor();
      load();
    } else {
      resetEditor();
    }
  }
);
</script>

<template>
  <woot-modal :show="show" full-width contained :on-close="close">
    <div
      class="flex flex-col self-start w-full gap-4 p-6 max-h-[90vh] overflow-y-auto"
    >
      <woot-modal-header
        class="!px-0 !pt-0"
        :header-title="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.TITLE')"
        :header-content="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.DESCRIPTION')"
      />

      <div class="flex justify-end">
        <Button
          icon="i-lucide-plus"
          size="sm"
          :label="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ADD')"
          @click="openCreate"
        />
      </div>

      <form
        v-if="showEditor"
        class="flex flex-col w-full gap-3 !p-4 border rounded-xl border-n-weak bg-n-alpha-black2 !self-stretch"
        @submit.prevent="save"
      >
        <Input
          v-model="form.question"
          :label="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.QUESTION')"
          :placeholder="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.QUESTION_PLACEHOLDER')"
        />
        <TextArea
          v-model="form.answer"
          :label="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ANSWER')"
          :placeholder="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ANSWER_PLACEHOLDER')"
          auto-height
          resize
          min-height="5rem"
          max-height="16rem"
        />
        <div class="flex justify-end gap-2">
          <Button
            faded
            slate
            size="sm"
            :label="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.CANCEL')"
            @click="resetEditor"
          />
          <Button
            size="sm"
            :is-loading="isSaving"
            :disabled="!form.question.trim() || !form.answer.trim()"
            :label="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.SAVE')"
            type="submit"
          />
        </div>
      </form>

      <p v-if="isLoading" class="mb-0 text-sm text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.LOADING') }}
      </p>
      <p v-else-if="!entries.length" class="mb-0 text-sm text-n-slate-11">
        {{ t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.EMPTY') }}
      </p>
      <div v-else class="overflow-x-auto border rounded-xl border-n-weak">
        <table class="w-full text-sm text-left border-collapse">
          <thead class="bg-n-alpha-1 text-xs text-n-slate-11">
            <tr>
              <th class="px-3 py-2 font-medium">
                {{ t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.QUESTION') }}
              </th>
              <th class="px-3 py-2 font-medium">
                {{ t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ANSWER') }}
              </th>
              <th class="px-3 py-2 font-medium">
                {{ t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.SOURCE') }}
              </th>
              <th class="px-3 py-2 font-medium text-right">
                {{ t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.ACTIONS') }}
              </th>
            </tr>
          </thead>
          <tbody>
            <tr
              v-for="entry in entries"
              :key="entry.id"
              class="border-t border-n-weak align-top"
            >
              <td
                class="px-3 py-2 font-medium text-n-slate-12 [overflow-wrap:anywhere]"
              >
                {{ entry.question }}
              </td>
              <td
                class="px-3 py-2 text-n-slate-11 whitespace-pre-wrap [overflow-wrap:anywhere]"
              >
                {{ entry.answer }}
              </td>
              <td class="px-3 py-2 whitespace-nowrap">
                <span
                  class="inline-flex px-2 py-0.5 text-xs font-medium rounded-md bg-n-slate-3 text-n-slate-11"
                >
                  {{ originLabel(entry.origin) }}
                </span>
                <span
                  v-if="entry.auto_approved"
                  class="inline-flex px-2 py-0.5 mt-1 text-xs font-medium rounded-md bg-n-teal-3 text-n-teal-11"
                >
                  {{ t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.AUTO_APPROVED') }}
                </span>
              </td>
              <td class="px-3 py-2">
                <div class="flex justify-end gap-1">
                  <Button
                    v-tooltip.top="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.EDIT')"
                    icon="i-lucide-pencil"
                    slate
                    sm
                    @click="openEdit(entry)"
                  />
                  <Button
                    v-tooltip.top="t('AI_TOOLS_SETTINGS.GAP_FAQ_ENTRIES.DELETE')"
                    icon="i-lucide-trash-2"
                    ruby
                    faded
                    sm
                    :is-loading="deletingId === entry.id"
                    @click="remove(entry)"
                  />
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>
  </woot-modal>
</template>
