// LLM streaming client — Node port of assistant/ModelCall.java (POST, no redirects, HTTP 200 only,
// 15s connect / 60s read, Bearer key) extended to SSE streaming for llm.chat.stream.
export const CONNECT_TIMEOUT_MS = 15000;
export const READ_TIMEOUT_MS = 60000;

// Incremental SSE parser: returns complete `data:` events and the unfinished remainder.
// N04: normalizes CRLF so standard \r\n\r\n event separators are handled, not only \n\n.
export function parseSseChunk(buf) {
  const events = []; let rest = buf.replace(/\r\n/g, '\n');
  let idx;
  while ((idx = rest.indexOf('\n\n')) >= 0) {
    const block = rest.slice(0, idx); rest = rest.slice(idx + 2);
    const dataLines = [];
    for (const line of block.split('\n')) {
      if (line.startsWith('data:')) dataLines.push(line.slice(5).replace(/^ /, ''));
    }
    if (dataLines.length) events.push(dataLines.join('\n'));
  }
  return { events, rest };
}

// transport.stream(url, headers, bodyObj, onEvent) -> Promise<{ status, fullText }>
export function createLlmClient({ baseUrl, key, transport }) {
  return {
    async chatStream({ messages, model, onDelta, signal }) {
      const headers = { 'Content-Type': 'application/json', Accept: 'text/event-stream', Authorization: 'Bearer ' + key };
      let full = '';
      const r = await transport.stream(baseUrl, headers, { model, messages, stream: true }, (data) => {
        if (signal?.aborted || data === '[DONE]') return;
        let delta = '';
        try { const j = JSON.parse(data); delta = (j.choices && j.choices[0] && (j.choices[0].delta?.content ?? j.choices[0].text)) || j.delta || ''; } catch { delta = data; }
        if (typeof delta === 'string' && delta) {
          if (onDelta) onDelta(delta);
          if (!signal?.aborted) full += delta;
        }
      }, { signal, connectTimeoutMs: CONNECT_TIMEOUT_MS, readTimeoutMs: READ_TIMEOUT_MS });
      if (r.status !== 200) throw Object.assign(new Error('llm HTTP ' + r.status), { code: 'HTTP_ERROR' });
      return { status: r.status, fullText: full };
    },
  };
}
