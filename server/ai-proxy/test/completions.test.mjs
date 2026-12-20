import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createCompletion, loadGroqConfig } from '../completions.mjs';

const prompt = { message: 'Synthetic question', language: 'en' };
const groq = { apiKey: 'test-groq-key', model: 'openai/gpt-oss-120b' };
const answer = content => Response.json({ choices: [{ message: { content } }] });
const upstreamError = status => new Response('private upstream body', { status });
const endpoint = 'https://api.groq.com/openai/v1/chat/completions';

function fixture(results, options = {}) {
  const calls = [], logs = [];
  const complete = createCompletion({
    groq,
    fetchImpl: async (url, request) => {
      calls.push({ url, ...request, body: JSON.parse(request.body) });
      const result = results.shift();
      if (typeof result === 'function') return result(request);
      if (!result) throw new Error('unexpected fetch');
      return result;
    },
    log: entry => logs.push(entry),
    ...options,
  });
  return { calls, logs, complete: (request, context) => complete(request, { allowGroq: true, ...context }) };
}

test('Groq gets exactly one request with bounded Arabic context and no Masari ID', async () => {
  const history = Array.from({ length: 12 }, (_, i) => ({
    role: i % 2 ? 'assistant' : 'user', content: 'د'.repeat(1000),
  }));
  const fx = fixture([answer('إجابة تجريبية')]);
  const request = { message: 'سؤال تجريبي', language: 'ar', history, uid: 'private-oracle-id' };
  assert.equal(await fx.complete(request), 'إجابة تجريبية');
  assert.deepEqual(fx.calls.map(c => c.url), [endpoint]);
  const call = fx.calls[0];
  assert.equal(call.headers.Authorization, 'Bearer test-groq-key');
  assert.equal(call.redirect, 'manual');
  assert.equal(call.body.model, 'openai/gpt-oss-120b');
  assert.equal(call.body.max_completion_tokens, 768);
  assert.equal(call.body.reasoning_effort, 'low');
  assert.equal(call.body.stream, false);
  assert.match(call.body.messages[0].content, /العربية/);
  assert.deepEqual(call.body.messages.slice(1, -1), history);
  assert.deepEqual(call.body.messages.at(-1), { role: 'user', content: 'سؤال تجريبي' });
  assert.doesNotMatch(JSON.stringify(call.body), /private-oracle-id|test-groq-key/);
  assert.doesNotMatch(JSON.stringify(fx.logs), /private-|test-groq-key|سؤال|إجابة/);
  assert.deepEqual(fx.logs.map(x => [x.provider, x.outcome]), [['groq', 'ok']]);
});

for (const [kind, reply] of [
  ['network error', () => { throw new Error('socket error'); }],
  ...[301, 400, 401, 402, 403, 404, 408, 422, 429, 502, 503].map(code => [String(code), upstreamError(code)]),
  ['invalid JSON', new Response('{invalid')],
  ['missing choice', Response.json({ choices: [] })],
]) {
  test(`fails closed with no retry or other provider on ${kind}`, async () => {
    const fx = fixture([reply]);
    await assert.rejects(fx.complete(prompt), { message: 'model_unavailable' });
    assert.deepEqual(fx.calls.map(c => c.url), [endpoint]);
    assert.equal(fx.logs.length, 1);
    assert.doesNotMatch(JSON.stringify(fx.logs), /private upstream body/);
  });
}

test('explicit provider refusals keep their localized reply without retrying', async () => {
  for (const choice of [
    { message: { content: null, refusal: 'refused' } },
    { finish_reason: 'content_filter', message: { content: '' } },
  ]) {
    const fx = fixture([Response.json({ choices: [choice] })]);
    assert.equal(await fx.complete(prompt), 'I can’t help with that request.');
    assert.deepEqual(fx.calls.map(c => c.url), [endpoint]);
  }
});

test('blank replies stay blank for the HTTP boundary and do not retry', async () => {
  const fx = fixture([answer('  ')]);
  assert.equal(await fx.complete(prompt), '');
  assert.deepEqual(fx.calls.map(c => c.url), [endpoint]);
});

test('uses an 8-second cap and the remaining admission budget; expiry sends nothing', async () => {
  const caps = [];
  for (const instant of [6_000, 18_000, 23_000]) {
    const fx = fixture([answer('OK')], { now: () => instant, timeout: ms => {
      caps.push(ms); return new AbortController().signal;
    } });
    if (instant < 23_000) assert.equal(await fx.complete(prompt, { startedAt: 0 }), 'OK');
    else {
      await assert.rejects(fx.complete(prompt, { startedAt: 0 }), { message: 'model_unavailable' });
      assert.equal(fx.calls.length, 0);
    }
  }
  assert.deepEqual(caps, [8_000, 5_000]);
});

test('timeout or client cancellation cannot start another provider', async () => {
  for (const timeoutCase of [true, false]) {
    const client = new AbortController(), timer = new AbortController();
    const fx = fixture([({ signal }) => {
      (timeoutCase ? timer : client).abort(); signal.throwIfAborted();
    }], { timeout: () => timer.signal });
    await assert.rejects(fx.complete(prompt, { signal: client.signal }), { message: 'model_unavailable' });
    assert.equal(fx.logs[0].outcome, timeoutCase ? 'timeout' : 'cancelled');
    assert.deepEqual(fx.calls.map(c => c.url), [endpoint]);
    client.abort();
    await assert.rejects(fx.complete(prompt, { signal: client.signal }), { message: 'model_unavailable' });
    assert.equal(fx.calls.length, 1);
  }
});

test('disabled Groq and a missing or non-boolean consent never reach the network', async () => {
  for (const allowGroq of [false, 'true', 1, undefined]) {
    const fx = fixture([]);
    await assert.rejects(fx.complete(prompt, { allowGroq }), { message: 'model_unavailable' });
    assert.equal(fx.calls.length, 0);
  }
  const disabled = loadGroqConfig({ GROQ_API_KEY_FILE: '/never-read' }, () => assert.fail('unexpected secret read'));
  assert.deepEqual(disabled, { outcome: 'disabled' });
  const fx = fixture([], { groq: disabled.config });
  await assert.rejects(fx.complete(prompt), { message: 'model_unavailable' });
  assert.equal(fx.calls.length, 0);
});

test('opt-in Groq setup works only with a readable mounted key and allowed model', () => {
  const enabled = { MASARI_GROQ_PRIMARY_ENABLED: 'true' };
  const withKey = { ...enabled, GROQ_API_KEY_FILE: '/run/secrets/groq_api_key' };
  assert.deepEqual(loadGroqConfig(enabled), { outcome: 'missing_key_file' });
  assert.deepEqual(loadGroqConfig(withKey, () => { throw new Error('private path'); }), { outcome: 'unreadable_key_file' });
  assert.deepEqual(loadGroqConfig(withKey, () => 'bad key 000'), { outcome: 'invalid_key' });
  assert.deepEqual(loadGroqConfig({ ...withKey, GROQ_MODEL: 'invalid' }), { outcome: 'invalid_model' });
  const result = loadGroqConfig(withKey, (path, encoding) => {
    assert.equal(path, withKey.GROQ_API_KEY_FILE);
    assert.equal(encoding, 'utf8');
    return 'test-groq-key\n';
  });
  assert.deepEqual(result, { outcome: 'enabled', config: groq });
});
