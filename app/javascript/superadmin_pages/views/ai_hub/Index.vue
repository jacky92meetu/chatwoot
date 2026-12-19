<script setup>
import { onBeforeUnmount } from 'vue';
import N8nSettingsIndex from 'dashboard/routes/dashboard/settings/n8nSettings/Index.vue';
import SnackbarContainer from 'dashboard/components/SnackbarContainer.vue';
import {
  n8nHubConfigsAPI,
  aiQuotaAPI,
  aiCreditsAPI,
  n8nAiCacheAPI,
  n8nAiHandoffAPI,
  n8nGapFeatureAPI,
  n8nActionChargesAPI,
  n8nAiUsageAPI,
  n8nReindexCooldownAPI,
  n8nSpokeLimitsAPI,
  n8nSpokeRoutingAPI,
  n8nHumanTakeoverAPI,
  n8nModelProvidersAPI,
  n8nRagImageSettingsAPI,
  n8nRagUploadSettingsAPI,
  n8nRagMediaSettingsAPI,
  n8nReindexScheduleAPI,
  n8nSpokeDescribeAPI,
  n8nReplySuggestionAPI,
  n8nPlaygroundLimitAPI,
  n8nAssistantSettingsAPI,
  n8nMessageSettingsAPI,
  n8nBehaviorSettingsAPI,
  n8nBuiltinIntentSettingsAPI,
  n8nOpenRouterSettingsAPI,
  n8nSpokeAllowedHostsSettingsAPI,
  n8nPackageLimitSettingsAPI,
  n8nPiiSettingsAPI,
  n8nRateLimitSettingsAPI,
  n8nDebugSettingsAPI,
} from 'dashboard/api/n8nSettings';

const props = defineProps({
  componentData: {
    type: Object,
    default: () => ({}),
  },
});

n8nHubConfigsAPI.setSuperAdminAccount(props.componentData.accountId);
aiQuotaAPI.setSuperAdminAccount(props.componentData.accountId);
aiCreditsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nAiCacheAPI.setSuperAdminAccount(props.componentData.accountId);
n8nAiHandoffAPI.setSuperAdminAccount(props.componentData.accountId);
n8nGapFeatureAPI.setSuperAdminAccount(props.componentData.accountId);
n8nActionChargesAPI.setSuperAdminAccount(props.componentData.accountId);
n8nAiUsageAPI.setSuperAdminAccount(props.componentData.accountId);
n8nReindexCooldownAPI.setSuperAdminAccount(props.componentData.accountId);
n8nSpokeLimitsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nSpokeRoutingAPI.setSuperAdminAccount(props.componentData.accountId);
n8nHumanTakeoverAPI.setSuperAdminAccount(props.componentData.accountId);
n8nModelProvidersAPI.setSuperAdminAccount(props.componentData.accountId);
n8nRagImageSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nRagUploadSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nRagMediaSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nReindexScheduleAPI.setSuperAdminAccount(props.componentData.accountId);
n8nSpokeDescribeAPI.setSuperAdminAccount(props.componentData.accountId);
n8nReplySuggestionAPI.setSuperAdminAccount(props.componentData.accountId);
n8nPlaygroundLimitAPI.setSuperAdminAccount(props.componentData.accountId);
n8nAssistantSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nMessageSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nBehaviorSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nBuiltinIntentSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nOpenRouterSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nSpokeAllowedHostsSettingsAPI.setSuperAdminAccount(
  props.componentData.accountId
);
n8nPackageLimitSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nPiiSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nRateLimitSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
n8nDebugSettingsAPI.setSuperAdminAccount(props.componentData.accountId);

onBeforeUnmount(() => {
  n8nHubConfigsAPI.setSuperAdminAccount(null);
  aiQuotaAPI.setSuperAdminAccount(null);
  aiCreditsAPI.setSuperAdminAccount(null);
  n8nAiCacheAPI.setSuperAdminAccount(null);
  n8nAiHandoffAPI.setSuperAdminAccount(null);
  n8nGapFeatureAPI.setSuperAdminAccount(null);
  n8nActionChargesAPI.setSuperAdminAccount(null);
  n8nAiUsageAPI.setSuperAdminAccount(null);
  n8nReindexCooldownAPI.setSuperAdminAccount(null);
  n8nSpokeLimitsAPI.setSuperAdminAccount(null);
  n8nSpokeRoutingAPI.setSuperAdminAccount(null);
  n8nHumanTakeoverAPI.setSuperAdminAccount(null);
  n8nModelProvidersAPI.setSuperAdminAccount(null);
  n8nRagImageSettingsAPI.setSuperAdminAccount(null);
  n8nRagUploadSettingsAPI.setSuperAdminAccount(null);
  n8nRagMediaSettingsAPI.setSuperAdminAccount(null);
  n8nReindexScheduleAPI.setSuperAdminAccount(null);
  n8nSpokeDescribeAPI.setSuperAdminAccount(null);
  n8nReplySuggestionAPI.setSuperAdminAccount(null);
  n8nPlaygroundLimitAPI.setSuperAdminAccount(null);
  n8nAssistantSettingsAPI.setSuperAdminAccount(null);
  n8nMessageSettingsAPI.setSuperAdminAccount(null);
  n8nBehaviorSettingsAPI.setSuperAdminAccount(null);
  n8nBuiltinIntentSettingsAPI.setSuperAdminAccount(null);
  n8nOpenRouterSettingsAPI.setSuperAdminAccount(null);
  n8nSpokeAllowedHostsSettingsAPI.setSuperAdminAccount(null);
  n8nPackageLimitSettingsAPI.setSuperAdminAccount(null);
  n8nPiiSettingsAPI.setSuperAdminAccount(null);
  n8nRateLimitSettingsAPI.setSuperAdminAccount(null);
  n8nDebugSettingsAPI.setSuperAdminAccount(null);
});
</script>

<template>
  <div class="w-full">
    <N8nSettingsIndex resource="hubConfigs" />
    <SnackbarContainer />
  </div>
</template>
