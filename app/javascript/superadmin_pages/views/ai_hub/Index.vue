<script setup>
import { onBeforeUnmount } from 'vue';
import { useI18n } from 'vue-i18n';
import N8nSettingsIndex from 'dashboard/routes/dashboard/settings/n8nSettings/Index.vue';
import SnackbarContainer from 'dashboard/components/SnackbarContainer.vue';
import {
  n8nHubConfigsAPI,
  aiQuotaAPI,
  aiCreditsAPI,
  n8nAiCacheAPI,
  n8nAiHandoffAPI,
  n8nGapFeatureAPI,
  n8nReindexCooldownAPI,
  n8nSpokeLimitsAPI,
  n8nModelProvidersAPI,
  n8nReindexScheduleAPI,
  n8nSpokeDescribeAPI,
  n8nPlaygroundLimitAPI,
} from 'dashboard/api/n8nSettings';

const props = defineProps({
  componentData: {
    type: Object,
    default: () => ({}),
  },
});

const { t } = useI18n();
const accountName = props.componentData.accountName || 'Account';
n8nHubConfigsAPI.setSuperAdminAccount(props.componentData.accountId);
aiQuotaAPI.setSuperAdminAccount(props.componentData.accountId);
aiCreditsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nAiCacheAPI.setSuperAdminAccount(props.componentData.accountId);
n8nAiHandoffAPI.setSuperAdminAccount(props.componentData.accountId);
n8nGapFeatureAPI.setSuperAdminAccount(props.componentData.accountId);
n8nReindexCooldownAPI.setSuperAdminAccount(props.componentData.accountId);
n8nSpokeLimitsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nModelProvidersAPI.setSuperAdminAccount(props.componentData.accountId);
n8nReindexScheduleAPI.setSuperAdminAccount(props.componentData.accountId);
n8nSpokeDescribeAPI.setSuperAdminAccount(props.componentData.accountId);
n8nPlaygroundLimitAPI.setSuperAdminAccount(props.componentData.accountId);

onBeforeUnmount(() => {
  n8nHubConfigsAPI.setSuperAdminAccount(null);
  aiQuotaAPI.setSuperAdminAccount(null);
  aiCreditsAPI.setSuperAdminAccount(null);
  n8nAiCacheAPI.setSuperAdminAccount(null);
  n8nAiHandoffAPI.setSuperAdminAccount(null);
  n8nGapFeatureAPI.setSuperAdminAccount(null);
  n8nReindexCooldownAPI.setSuperAdminAccount(null);
  n8nSpokeLimitsAPI.setSuperAdminAccount(null);
  n8nModelProvidersAPI.setSuperAdminAccount(null);
  n8nReindexScheduleAPI.setSuperAdminAccount(null);
  n8nSpokeDescribeAPI.setSuperAdminAccount(null);
  n8nPlaygroundLimitAPI.setSuperAdminAccount(null);
});
</script>

<template>
  <div class="w-full">
    <div
      class="flex flex-wrap items-center justify-between gap-3 px-4 py-3 mb-4 border rounded-xl border-n-weak"
    >
      <div>
        <h2 class="mb-0 text-heading-2 text-n-slate-12">
          {{ t('N8N_SETTINGS.AI_HUB.TITLE') }}
        </h2>
        <p class="mb-0 text-sm text-n-slate-11">
          {{ t('N8N_SETTINGS.AI_HUB.SUBTITLE', { accountName }) }}
        </p>
      </div>
      <a href="/super_admin/ai_packages" class="button">
        {{ t('N8N_SETTINGS.AI_HUB.BACK') }}
      </a>
    </div>
    <N8nSettingsIndex resource="hubConfigs" />
    <SnackbarContainer />
  </div>
</template>
