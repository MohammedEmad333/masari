import { readFileSync } from 'node:fs';

const GROQ_URL = 'https://api.groq.com/openai/v1/chat/completions';
const GROQ_DEFAULT_MODEL = 'openai/gpt-oss-120b';
const MAX_TOKENS = 768;
const ADMISSION_BUDGET_MS = 23_000;
const GROQ_MS = 8_000;
const AR_REFUSAL = 'لا يمكنني المساعدة في هذا الطلب.';
const EN_REFUSAL = 'I can’t help with that request.';

export function loadGroqConfig(env = process.env, readFile = readFileSync) {
  if (env.MASARI_GROQ_PRIMARY_ENABLED !== 'true') return { outcome: 'disabled' };
  const model = env.GROQ_MODEL || GROQ_DEFAULT_MODEL;
  // This adapter is configured and tested for the GPT-OSS family only.
  if (![GROQ_DEFAULT_MODEL, 'openai/gpt-oss-20b'].includes(model)) return { outcome: 'invalid_model' };
  if (!env.GROQ_API_KEY_FILE) return { outcome: 'missing_key_file' };
  try {
    const apiKey = readFile(env.GROQ_API_KEY_FILE, 'utf8').trim();
    if (apiKey.length < 10 || /\s/.test(apiKey)) return { outcome: 'invalid_key' };
    return { outcome: 'enabled', config: { apiKey, model } };
  } catch {
    return { outcome: 'unreadable_key_file' };
  }
}

function formatMessages({ message, language, history = [] }) {
  return [
    {
      role: 'system',
      content: language === 'ar'
        ? 'أنت مساعد دراسي. أجب بالعربية بإيجاز. لا تدّعِ وصولك إلى تقويم أو مهام المستخدم. لا تزعم تنفيذ تنبيه أو تعديل.'
        : 'You are a study assistant. Reply concisely in English. Never claim access to the user calendar or tasks, or claim to schedule or edit anything.',
    },
    ...history.map(({ role, content }) => ({ role, content })),
    { role: 'user', content: message },
  ];
}

function classify(payload, language) {
  const choice = payload?.choices?.[0];
  const content = choice?.message?.content;
  const refusal = choice?.message?.refusal;
  if (choice?.finish_reason === 'content_filter' ||
      (typeof refusal === 'string' && refusal.trim())) {
    return {
      outcome: 'refused',
      answer: language === 'ar' ? AR_REFUSAL : EN_REFUSAL,
    };
  }
  if (typeof content === 'string' && content.trim()) return { outcome: 'ok', answer: content };
  if (typeof content === 'string') return { outcome: 'empty' };
  return { outcome: 'malformed' };
}

async function callProvider({ fetchImpl, url, apiKey, body, signal, requestSignal, language }) {
  try {
    signal.throwIfAborted();
    const response = await fetchImpl(url, {
      method: 'POST',
      redirect: 'manual',
      headers: { Authorization: 'Bearer ' + apiKey, 'Content-Type': 'application/json' },
      signal,
      body: JSON.stringify(body),
    });
    signal.throwIfAborted();
    if (!response.ok) {
      void response.body?.cancel().catch(() => {});
      return {
        outcome: response.status === 429 ? 'upstream_rate_limited' :
          response.status === 408 || response.status >= 500 ? 'upstream_retryable' : 'upstream_rejected',
        status: response.status,
      };
    }
    try {
      const payload = await response.json();
      signal.throwIfAborted();
      return classify(payload, language);
    } catch (error) {
      if (signal.aborted || !(error instanceof SyntaxError)) throw error;
      return { outcome: 'malformed' };
    }
  } catch {
    return { outcome: requestSignal?.aborted ? 'cancelled' : signal.aborted ? 'timeout' : 'network' };
  }
}

export function createCompletion({
  groq, fetchImpl = globalThis.fetch, log = () => {},
  now = () => performance.now(), timeout = ms => AbortSignal.timeout(ms),
}) {
  return async function complete(request, { signal: requestSignal, startedAt = now(), allowGroq = false } = {}) {
    if (!groq || allowGroq !== true || requestSignal?.aborted) throw new Error('model_unavailable');
    const start = now();
    const remaining = Math.min(GROQ_MS, Math.floor(startedAt + ADMISSION_BUDGET_MS - start));
    if (remaining <= 0) throw new Error('model_unavailable');
    const timer = timeout(remaining);
    const signal = requestSignal ? AbortSignal.any([requestSignal, timer]) : timer;
    const result = await callProvider({
      fetchImpl, url: GROQ_URL, apiKey: groq.apiKey, signal, requestSignal, language: request.language,
      body: {
        model: groq.model, max_completion_tokens: MAX_TOKENS, reasoning_effort: 'low',
        stream: false, messages: formatMessages(request),
      },
    });
    log({ event: 'ai_provider_attempt', provider: 'groq', outcome: result.outcome,
      ...(result.status === undefined ? {} : { status: result.status }),
      latencyMs: Math.max(0, Math.round(now() - start)) });
    if (result.outcome === 'ok' || result.outcome === 'refused') return result.answer;
    if (result.outcome === 'empty') return '';
    throw new Error('model_unavailable');
  };
}
