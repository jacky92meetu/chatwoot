import { emitter } from 'shared/helpers/mitt';

export const AI_USAGE_CHANGED = 'ai_tools-ai-usage-changed';

export const notifyAiUsageChanged = () => emitter.emit(AI_USAGE_CHANGED);
