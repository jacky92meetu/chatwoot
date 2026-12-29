import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { getHelpUrlForFeature } from '../featureHelper';

describe('getHelpUrlForFeature', () => {
  beforeEach(() => {
    window.globalConfig = { BRAND_URL: 'http://localhost:8888/' };
  });

  afterEach(() => {
    delete window.globalConfig;
  });

  it('builds AI documentation URLs from the configured brand URL', () => {
    expect(getHelpUrlForFeature('ai_knowledge_base')).toBe(
      'http://localhost:8888/docs/ai/knowledge-sources/'
    );
    expect(getHelpUrlForFeature('ai_settings')).toBe(
      'http://localhost:8888/docs/ai/ai-settings/'
    );
    expect(getHelpUrlForFeature('ai_spoke_apis')).toBe(
      'http://localhost:8888/docs/ai/spokes-and-apis/'
    );
    expect(getHelpUrlForFeature('ai_playground')).toBe(
      'http://localhost:8888/docs/ai/playground/'
    );
  });

  it('keeps existing non-AI help URLs unchanged', () => {
    expect(getHelpUrlForFeature('agents')).toBe('https://chwt.app/hc/agents');
    expect(getHelpUrlForFeature('unknown_feature')).toBeUndefined();
  });
});
