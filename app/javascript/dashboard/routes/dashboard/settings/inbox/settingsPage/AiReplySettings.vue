<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'vuex';
import { useAlert } from 'dashboard/composables';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import SettingsFieldSection from 'dashboard/components-next/Settings/SettingsFieldSection.vue';
import SettingsToggleSection from 'dashboard/components-next/Settings/SettingsToggleSection.vue';
import TagMultiSelectComboBox from 'dashboard/components-next/combobox/TagMultiSelectComboBox.vue';
import WhatsappChannelAPI from 'dashboard/api/channel/whatsappChannel';

const props = defineProps({
  inbox: { type: Object, required: true },
});

const { t } = useI18n();
const store = useStore();
const groups = ref([]);
const isLoadingGroups = ref(false);
const isSaving = ref(false);
const form = reactive({
  reply_in_direct: true,
  reply_in_groups: false,
  reply_to_customer: false,
  reply_to_self: false,
  followup_after_keyword: false,
  human_takeover_mode: 'default',
  human_takeover_auto_return: 'default',
  human_takeover_minutes: '',
  human_takeover_resume_keyword: '',
  keyword: '',
  group_ids: [],
});

const groupOptions = computed(() =>
  groups.value.map(group => ({
    value: String(group.id),
    label: group.name || group.id,
  }))
);

const resetForm = () => {
  const settings = props.inbox.ai_reply_settings || {};
  form.reply_in_direct =
    settings.reply_in_direct !== false && settings.reply_in_direct !== 'false';
  form.reply_in_groups =
    settings.reply_in_groups === true || settings.reply_in_groups === 'true';
  form.reply_to_customer =
    settings.reply_to_customer === true ||
    settings.reply_to_customer === 'true';
  form.reply_to_self =
    settings.reply_to_self === true || settings.reply_to_self === 'true';
  form.followup_after_keyword =
    settings.followup_after_keyword === true ||
    settings.followup_after_keyword === 'true';
  const takeover = settings.human_takeover_enabled;
  if (takeover === true || takeover === 'true') {
    form.human_takeover_mode = 'on';
  } else if (takeover === false || takeover === 'false') {
    form.human_takeover_mode = 'off';
  } else {
    form.human_takeover_mode = 'default';
  }
  const autoReturn = settings.human_takeover_auto_return;
  if (autoReturn === true || autoReturn === 'true') {
    form.human_takeover_auto_return = 'on';
  } else if (autoReturn === false || autoReturn === 'false') {
    form.human_takeover_auto_return = 'off';
  } else {
    form.human_takeover_auto_return = 'default';
  }
  form.human_takeover_minutes = settings.human_takeover_minutes || '';
  form.human_takeover_resume_keyword =
    settings.human_takeover_resume_keyword || '';
  form.keyword = settings.keyword || '';
  form.group_ids = Array(settings.group_ids || [])
    .map(String)
    .filter(Boolean);
};

const loadGroups = async () => {
  isLoadingGroups.value = true;
  try {
    const { data } = await WhatsappChannelAPI.getWhatsappGroups(props.inbox.id);
    groups.value = data.groups || [];
  } catch {
    groups.value = [];
  } finally {
    isLoadingGroups.value = false;
  }
};

const save = async () => {
  isSaving.value = true;
  try {
    await store.dispatch('inboxes/updateInbox', {
      id: props.inbox.id,
      formData: false,
      ai_reply_settings: {
        reply_in_direct: form.reply_in_direct,
        reply_in_groups: form.reply_in_groups,
        reply_to_customer: form.reply_to_customer,
        reply_to_self: form.reply_to_self,
        followup_after_keyword: form.followup_after_keyword,
        human_takeover_enabled:
          { on: true, off: false }[form.human_takeover_mode] ?? '',
        human_takeover_auto_return:
          { on: true, off: false }[form.human_takeover_auto_return] ?? '',
        human_takeover_minutes: form.human_takeover_minutes || '',
        human_takeover_resume_keyword:
          form.human_takeover_resume_keyword.trim(),
        keyword: form.keyword.trim(),
        group_ids: form.group_ids.filter(Boolean),
      },
    });
    useAlert(t('INBOX_MGMT.AI_REPLY_SETTINGS.SAVED'));
  } catch {
    useAlert(t('INBOX_MGMT.AI_REPLY_SETTINGS.SAVE_ERROR'));
  } finally {
    isSaving.value = false;
  }
};

onMounted(() => {
  resetForm();
  loadGroups();
});
</script>

<template>
  <SettingsFieldSection
    v-if="inbox.personal_whatsapp"
    :label="t('INBOX_MGMT.AI_REPLY_SETTINGS.TITLE')"
    :help-text="t('INBOX_MGMT.AI_REPLY_SETTINGS.DESCRIPTION')"
  >
    <div class="flex flex-col gap-3">
      <SettingsToggleSection
        v-model="form.reply_in_direct"
        :header="t('INBOX_MGMT.AI_REPLY_SETTINGS.DIRECT.TITLE')"
        :description="t('INBOX_MGMT.AI_REPLY_SETTINGS.DIRECT.DESCRIPTION')"
      />

      <SettingsToggleSection
        v-model="form.reply_in_groups"
        :header="t('INBOX_MGMT.AI_REPLY_SETTINGS.GROUPS.TITLE')"
        :description="t('INBOX_MGMT.AI_REPLY_SETTINGS.GROUPS.DESCRIPTION')"
      />

      <div v-if="form.reply_in_groups" class="flex flex-col gap-2">
        <TagMultiSelectComboBox
          v-model="form.group_ids"
          :options="groupOptions"
          :placeholder="t('INBOX_MGMT.AI_REPLY_SETTINGS.GROUPS.PLACEHOLDER')"
          :search-placeholder="t('INBOX_MGMT.AI_REPLY_SETTINGS.GROUPS.SEARCH')"
          :empty-state="t('INBOX_MGMT.AI_REPLY_SETTINGS.GROUPS.EMPTY')"
        />
        <div class="flex items-center gap-2">
          <Button
            size="sm"
            faded
            slate
            :label="t('INBOX_MGMT.AI_REPLY_SETTINGS.GROUPS.REFRESH')"
            :is-loading="isLoadingGroups"
            @click="loadGroups"
          />
          <span class="text-xs text-n-slate-11">
            {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.GROUPS.HINT') }}
          </span>
        </div>
      </div>

      <Input
        v-model="form.keyword"
        :label="t('INBOX_MGMT.AI_REPLY_SETTINGS.KEYWORD.TITLE')"
        :placeholder="t('INBOX_MGMT.AI_REPLY_SETTINGS.KEYWORD.PLACEHOLDER')"
        :message="t('INBOX_MGMT.AI_REPLY_SETTINGS.KEYWORD.DESCRIPTION')"
      />

      <SettingsToggleSection
        v-model="form.reply_to_customer"
        :header="t('INBOX_MGMT.AI_REPLY_SETTINGS.QUOTE.TITLE')"
        :description="t('INBOX_MGMT.AI_REPLY_SETTINGS.QUOTE.DESCRIPTION')"
      />

      <SettingsToggleSection
        v-model="form.followup_after_keyword"
        :header="t('INBOX_MGMT.AI_REPLY_SETTINGS.FOLLOWUP.TITLE')"
        :description="t('INBOX_MGMT.AI_REPLY_SETTINGS.FOLLOWUP.DESCRIPTION')"
      />

      <SettingsToggleSection
        v-model="form.reply_to_self"
        :header="t('INBOX_MGMT.AI_REPLY_SETTINGS.SELF_CHAT.TITLE')"
        :description="t('INBOX_MGMT.AI_REPLY_SETTINGS.SELF_CHAT.DESCRIPTION')"
      />

      <div class="flex flex-col gap-2">
        <span class="text-sm font-medium text-n-slate-12">
          {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.TITLE') }}
        </span>
        <span class="text-xs text-n-slate-11">
          {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.DESCRIPTION') }}
        </span>
        <select v-model="form.human_takeover_mode" class="!mb-0">
          <option value="default">
            {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MODE_DEFAULT') }}
          </option>
          <option value="on">
            {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MODE_ON') }}
          </option>
          <option value="off">
            {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MODE_OFF') }}
          </option>
        </select>
        <div v-if="form.human_takeover_mode !== 'off'" class="flex gap-3">
          <Input
            v-model="form.human_takeover_minutes"
            type="number"
            :label="t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MINUTES')"
            :placeholder="
              t(
                'INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MINUTES_PLACEHOLDER'
              )
            "
          />
          <Input
            v-model="form.human_takeover_resume_keyword"
            :label="t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.KEYWORD')"
            :placeholder="
              t(
                'INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.KEYWORD_PLACEHOLDER'
              )
            "
          />
        </div>
        <label
          v-if="form.human_takeover_mode !== 'off'"
          class="block mt-3 text-sm"
        >
          {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.AUTO_RETURN') }}
          <select v-model="form.human_takeover_auto_return" class="!mb-0">
            <option value="default">
              {{
                t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MODE_DEFAULT')
              }}
            </option>
            <option value="on">
              {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MODE_ON') }}
            </option>
            <option value="off">
              {{ t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.MODE_OFF') }}
            </option>
          </select>
          <span class="block mt-1 text-xs text-n-slate-11">
            {{
              t('INBOX_MGMT.AI_REPLY_SETTINGS.HUMAN_TAKEOVER.AUTO_RETURN_HINT')
            }}
          </span>
        </label>
      </div>

      <div class="flex justify-end">
        <Button
          size="sm"
          :label="t('INBOX_MGMT.AI_REPLY_SETTINGS.SAVE')"
          :is-loading="isSaving"
          @click="save"
        />
      </div>
    </div>
  </SettingsFieldSection>
</template>
