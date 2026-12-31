import fs from 'node:fs';
import path from 'node:path';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { generateText } from 'ai';
import { getModel } from '@/lib/ai/providers';
import { parseModelConfig } from '@/lib/server/model-config/openmaic-yml';
import { resolveSlot } from '@/lib/server/model-config/resolve-slot';
import { resolveMediaSlot } from '@/lib/server/model-config/media';
import { setDeploymentConfigForTests } from '@/lib/server/model-config/runtime';
import { slotLanguageModel } from '@/lib/server/model-config/llm';
import { attachedModelFallback } from '@/lib/ai/model-fallbacks';

const read = (name: string) => fs.readFileSync(path.resolve(__dirname, '../../..', name), 'utf8');
const gemini = 'gemini:gemini-3.5-flash-lite';
const groq = 'groq:openai/gpt-oss-120b';
const env = {
  GOOGLE_API_KEY: 'test-gemini',
  OURCLASS_TTS_API_KEY: 'test-kokoro',
  GROQ_API_KEY: 'test-groq',
  OURCLASS_LLM_PRIMARY: gemini,
  OURCLASS_LLM_FALLBACK: groq,
};
const groqTarget = {
  providerId: 'groq',
  presetId: 'openai-compatible',
  registryId: 'openai',
  baseUrl: 'https://api.groq.com/openai/v1',
  modelId: 'openai/gpt-oss-120b',
  apiKey: 'test-groq',
  declaredContextWindow: 131072,
  declaredVision: false,
};

afterEach(() => setDeploymentConfigForTests());

describe('OurClass Groq profile', () => {
  it('preserves existing providers, non-language slots and operator-only access', async () => {
    const baseline = parseModelConfig(read('openmaic.gemini-kokoro.example.yml'), { env });
    const config = parseModelConfig(read('openmaic.gemini-groq-kokoro.example.yml'), { env });
    expect(config.providers?.gemini).toEqual(baseline.providers?.gemini);
    expect(config.providers?.['local-speech']).toEqual(baseline.providers?.['local-speech']);
    expect(config.slots).toEqual({ ...baseline.slots, llm: { model: gemini, fallback: groq } });
    expect(config.lock).toBe('all');
    expect(config.allowUserKeys).toBe(false);
    setDeploymentConfigForTests({ layer: { source: 'deployment', config }, legacy: false, notices: [] });
    const speech = await resolveMediaSlot('tts', { workspaceId: null });
    expect(speech).toMatchObject({ serviceId: 'local-speech', modelId: 'kokoro', apiKey: env.OURCLASS_TTS_API_KEY });
  });

  it.each([
    ['fallback', gemini, groq],
    ['primary', groq, gemini],
  ])('resolves the course and agent slots correctly in %s mode', async (mode, primary, fallback) => {
    const config = parseModelConfig(read('openmaic.gemini-groq-kokoro.example.yml'), {
      env: { ...env, OURCLASS_LLM_PRIMARY: primary, OURCLASS_LLM_FALLBACK: fallback },
    });
    const layer = { source: 'deployment' as const, config };
    for (const slot of ['agent', 'classroom', 'course.outline', 'course.content.slide'] as const) {
      const resolution = resolveSlot(slot, [layer]);
      expect(resolution).toMatchObject({ status: 'assigned', locked: true });
      if (resolution.status !== 'assigned') throw Error('Expected a configured slot');
      if (mode === 'fallback') {
        expect(resolution.providerId).toBe('gemini');
        expect(resolution.fallback).toMatchObject(groqTarget);
        const connection = await slotLanguageModel(resolution, slot === 'agent');
        const retry = await attachedModelFallback(connection.model)?.();
        expect(retry?.modelString).toBe('openai:openai/gpt-oss-120b');
      } else {
        expect(resolution).toMatchObject(groqTarget);
        expect(resolution.fallback?.providerId).toBe('gemini');
        const connection = await slotLanguageModel(resolution, slot === 'agent');
        expect(connection.modelInfo?.contextWindow).toBe(131072);
        expect(connection.modelInfo?.capabilities?.vision).toBe(false);
      }
    }
  });

  it('rejects missing Groq credentials before loading', () => {
    expect(() => parseModelConfig(read('openmaic.gemini-groq-kokoro.example.yml'), {
      env: { ...env, GROQ_API_KEY: '' },
    })).toThrow();
  });

  it('sends the model ID and bearer key to the Groq chat-completions endpoint', async () => {
    const mockFetch = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
      expect(String(input)).toBe('https://api.groq.com/openai/v1/chat/completions');
      expect(new Headers(init?.headers).get('authorization')).toBe('Bearer test-groq');
      expect(JSON.parse(String(init?.body))).toMatchObject({ model: 'openai/gpt-oss-120b' });
      return new Response(JSON.stringify({
        id: 'mock', object: 'chat.completion', created: 1, model: 'openai/gpt-oss-120b',
        choices: [{ index: 0, message: { role: 'assistant', content: 'GROQ_OK' }, finish_reason: 'stop' }],
        usage: { prompt_tokens: 8, completion_tokens: 3, total_tokens: 11 },
      }), { headers: { 'content-type': 'application/json' } });
    });
    const { model } = getModel({
      providerId: 'openai', modelId: 'openai/gpt-oss-120b', apiKey: env.GROQ_API_KEY,
      baseUrl: 'https://api.groq.com/openai/v1', fetchImpl: mockFetch,
    });
    const result = await generateText({ model, prompt: 'Simple synthetic test', maxRetries: 0 });
    expect(result.text).toBe('GROQ_OK');
    expect(mockFetch).toHaveBeenCalledTimes(1);
  });
});
