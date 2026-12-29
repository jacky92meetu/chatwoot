<script setup>
import { onBeforeUnmount } from 'vue';
import AiToolsSettingsIndex from 'dashboard/routes/dashboard/settings/aiToolsSettings/Index.vue';
import SnackbarContainer from 'dashboard/components/SnackbarContainer.vue';
import {
  aiToolsHubConfigsAPI,
  aiQuotaAPI,
  aiCreditsAPI,
  aiToolsAiCacheAPI,
  aiToolsAiAvailabilityAPI,
  aiToolsAiHandoffAPI,
  aiToolsGapFeatureAPI,
  aiToolsActionChargesAPI,
  aiToolsAiUsageAPI,
  aiToolsReindexCooldownAPI,
  aiToolsSpokeLimitsAPI,
  aiToolsSpokeRoutingAPI,
  aiToolsHumanTakeoverAPI,
  aiToolsModelProvidersAPI,
  aiToolsRagImageSettingsAPI,
  aiToolsRagUploadSettingsAPI,
  aiToolsRagMediaSettingsAPI,
  aiToolsReindexScheduleAPI,
  aiToolsSpokeDescribeAPI,
  aiToolsReplySuggestionAPI,
  aiToolsPlaygroundLimitAPI,
  aiToolsAssistantSettingsAPI,
  aiToolsMessageSettingsAPI,
  aiToolsBehaviorSettingsAPI,
  aiToolsBuiltinIntentSettingsAPI,
  aiToolsOpenRouterSettingsAPI,
  aiToolsSpokeAllowedHostsSettingsAPI,
  aiToolsPackageLimitSettingsAPI,
  aiToolsPiiSettingsAPI,
  aiToolsRateLimitSettingsAPI,
  aiToolsDebugSettingsAPI,
} from 'dashboard/api/aiToolsSettings';

const props = defineProps({
  componentData: {
    type: Object,
    default: () => ({}),
  },
});

aiToolsHubConfigsAPI.setSuperAdminAccount(props.componentData.accountId);
aiQuotaAPI.setSuperAdminAccount(props.componentData.accountId);
aiCreditsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsAiCacheAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsAiAvailabilityAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsAiHandoffAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsGapFeatureAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsActionChargesAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsAiUsageAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsReindexCooldownAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsSpokeLimitsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsSpokeRoutingAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsHumanTakeoverAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsModelProvidersAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsRagImageSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsRagUploadSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsRagMediaSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsReindexScheduleAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsSpokeDescribeAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsReplySuggestionAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsPlaygroundLimitAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsAssistantSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsMessageSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsBehaviorSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsBuiltinIntentSettingsAPI.setSuperAdminAccount(
  props.componentData.accountId
);
aiToolsOpenRouterSettingsAPI.setSuperAdminAccount(
  props.componentData.accountId
);
aiToolsSpokeAllowedHostsSettingsAPI.setSuperAdminAccount(
  props.componentData.accountId
);
aiToolsPackageLimitSettingsAPI.setSuperAdminAccount(
  props.componentData.accountId
);
aiToolsPiiSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsRateLimitSettingsAPI.setSuperAdminAccount(props.componentData.accountId);
aiToolsDebugSettingsAPI.setSuperAdminAccount(props.componentData.accountId);

onBeforeUnmount(() => {
  aiToolsHubConfigsAPI.setSuperAdminAccount(null);
  aiQuotaAPI.setSuperAdminAccount(null);
  aiCreditsAPI.setSuperAdminAccount(null);
  aiToolsAiCacheAPI.setSuperAdminAccount(null);
  aiToolsAiAvailabilityAPI.setSuperAdminAccount(null);
  aiToolsAiHandoffAPI.setSuperAdminAccount(null);
  aiToolsGapFeatureAPI.setSuperAdminAccount(null);
  aiToolsActionChargesAPI.setSuperAdminAccount(null);
  aiToolsAiUsageAPI.setSuperAdminAccount(null);
  aiToolsReindexCooldownAPI.setSuperAdminAccount(null);
  aiToolsSpokeLimitsAPI.setSuperAdminAccount(null);
  aiToolsSpokeRoutingAPI.setSuperAdminAccount(null);
  aiToolsHumanTakeoverAPI.setSuperAdminAccount(null);
  aiToolsModelProvidersAPI.setSuperAdminAccount(null);
  aiToolsRagImageSettingsAPI.setSuperAdminAccount(null);
  aiToolsRagUploadSettingsAPI.setSuperAdminAccount(null);
  aiToolsRagMediaSettingsAPI.setSuperAdminAccount(null);
  aiToolsReindexScheduleAPI.setSuperAdminAccount(null);
  aiToolsSpokeDescribeAPI.setSuperAdminAccount(null);
  aiToolsReplySuggestionAPI.setSuperAdminAccount(null);
  aiToolsPlaygroundLimitAPI.setSuperAdminAccount(null);
  aiToolsAssistantSettingsAPI.setSuperAdminAccount(null);
  aiToolsMessageSettingsAPI.setSuperAdminAccount(null);
  aiToolsBehaviorSettingsAPI.setSuperAdminAccount(null);
  aiToolsBuiltinIntentSettingsAPI.setSuperAdminAccount(null);
  aiToolsOpenRouterSettingsAPI.setSuperAdminAccount(null);
  aiToolsSpokeAllowedHostsSettingsAPI.setSuperAdminAccount(null);
  aiToolsPackageLimitSettingsAPI.setSuperAdminAccount(null);
  aiToolsPiiSettingsAPI.setSuperAdminAccount(null);
  aiToolsRateLimitSettingsAPI.setSuperAdminAccount(null);
  aiToolsDebugSettingsAPI.setSuperAdminAccount(null);
});
</script>

<template>
  <div class="w-full">
    <AiToolsSettingsIndex resource="hubConfigs" show-usage-date-filter />
    <SnackbarContainer />
  </div>
</template>
