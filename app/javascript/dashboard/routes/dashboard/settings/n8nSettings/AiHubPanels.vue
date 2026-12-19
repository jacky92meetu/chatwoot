<script setup>
import AssistantSettingsPanel from './AssistantSettingsPanel.vue';
import MessageSettingsPanel from './MessageSettingsPanel.vue';
import BehaviorSettingsPanel from './BehaviorSettingsPanel.vue';
import BuiltinIntentsPanel from './BuiltinIntentsPanel.vue';
import ModelProvidersPanel from './ModelProvidersPanel.vue';
import RagSettingsPanel from './RagSettingsPanel.vue';
import PackageLimitPanel from './PackageLimitPanel.vue';
import AiCachePanel from './AiCachePanel.vue';
import SpokeSettingsPanel from './SpokeSettingsPanel.vue';
import SpokeAllowedHostsPanel from './SpokeAllowedHostsPanel.vue';
import HumanTakeoverPanel from './HumanTakeoverPanel.vue';
import PlaygroundLimitPanel from './PlaygroundLimitPanel.vue';
import GapFeaturePanel from './GapFeaturePanel.vue';
import ReplySuggestionPanel from './ReplySuggestionPanel.vue';
import AiOnlyModePanel from './AiOnlyModePanel.vue';
import OpenRouterKeyPanel from './OpenRouterKeyPanel.vue';
import PiiSettingsPanel from './PiiSettingsPanel.vue';
import RateLimitSettingsPanel from './RateLimitSettingsPanel.vue';
import DebugSettingsPanel from './DebugSettingsPanel.vue';
import AiActionChargesPanel from './AiActionChargesPanel.vue';
import AiUsagePanel from './AiUsagePanel.vue';
</script>

<template>
  <div>
    <AiUsagePanel />
    <AssistantSettingsPanel />
    <MessageSettingsPanel />
    <BuiltinIntentsPanel />
    <BehaviorSettingsPanel />
    <RateLimitSettingsPanel />
    <ModelProvidersPanel />
    <OpenRouterKeyPanel />
    <RagSettingsPanel />
    <PackageLimitPanel />
    <AiCachePanel />
    <PiiSettingsPanel />
    <SpokeSettingsPanel />
    <SpokeAllowedHostsPanel />
    <HumanTakeoverPanel />
    <PlaygroundLimitPanel />
    <ReplySuggestionPanel />
    <GapFeaturePanel />
    <AiOnlyModePanel />
    <AiActionChargesPanel />
    <DebugSettingsPanel />
  </div>
</template>
