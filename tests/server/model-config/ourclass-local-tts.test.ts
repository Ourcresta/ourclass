/** The opt-in VPS profile must stay locked, private and compatible with the
 * existing OpenAI speech adapter. No real keys or external requests in tests. */
import fs from 'node:fs';
import path from 'node:path';
import { afterEach, describe, expect, it } from 'vitest';

import { parseModelConfig } from '@/lib/server/model-config/openmaic-yml';
import { resolveMediaSlot } from '@/lib/server/model-config/media';
import { setDeploymentConfigForTests } from '@/lib/server/model-config/runtime';
import { audioEndpointPolicy } from '@/lib/server/audio-provider-fetch';

const root = path.resolve(__dirname, '../../..');
const read = (filename: string) => fs.readFileSync(path.join(root, filename), 'utf8');
const env = { GOOGLE_API_KEY: 'test-gemini', OURCLASS_TTS_API_KEY: 'test-local-speech' };

afterEach(() => setDeploymentConfigForTests());

describe('OurClass local Kokoro profile', () => {
  it('adds only local speech to the existing locked Gemini profile', async () => {
    const original = parseModelConfig(read('openmaic.gemini.example.yml'), { env });
    const config = parseModelConfig(read('openmaic.gemini-kokoro.example.yml'), { env });
    expect(config.providers?.gemini).toEqual(original.providers?.gemini);
    expect(config.slots).toEqual({ ...original.slots, tts: 'local-speech:kokoro' });
    expect(config.lock).toBe('all');
    expect(config.allowUserKeys).toBe(false);
    setDeploymentConfigForTests({
      layer: { source: 'deployment', config },
      legacy: false,
      notices: [],
    });
    const connection = await resolveMediaSlot('tts', { workspaceId: null });
    expect(connection).toMatchObject({
      providerId: 'openai-tts',
      serviceId: 'local-speech',
      modelId: 'kokoro',
      baseUrl: 'http://kokoro:8880/v1',
      apiKey: env.OURCLASS_TTS_API_KEY,
      managed: true,
      options: { defaultVoice: 'am_michael' },
    });
    expect(connection.voices?.map((voice) => voice.id)).toEqual([
      'am_michael',
      'am_adam',
      'af_heart',
    ]);
    expect(audioEndpointPolicy(connection).allowLocalNetworks).toBe(true);
    expect(audioEndpointPolicy({ publicOnly: true }).allowLocalNetworks).toBe(false);
  });

  it('refuses to parse a profile without a local speech key', () => {
    expect(() =>
      parseModelConfig(read('openmaic.gemini-kokoro.example.yml'), {
        env: { GOOGLE_API_KEY: 'test-gemini' },
      }),
    ).toThrow();
  });
});
