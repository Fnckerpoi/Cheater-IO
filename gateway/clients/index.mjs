// Client factory + real Node transports. Production wires real endpoints/credentials here;
// the loopback selftest injects mock transports from backends/mock.mjs instead.
import https from 'node:https';
import http from 'node:http';
import { createDshClient } from './dsh.mjs';
import { createCortrixClient } from './cortrix.mjs';
import { createLlmClient } from './llm.mjs';
import { createTtsClient } from './tts.mjs';
import { parseSseChunk } from './llm.mjs';
// The MCP adapter matches JSON-RPC ids and bounds the entire stream, including skipped events.
function cortrixPost(url, headers, body, opts = {}) {
  return new Promise((resolve, reject) => {
    const u = new URL(url);
    const mod = u.protocol === 'http:' ? http : https;
    const r = mod.request(u, { method: 'POST', headers, signal: opts.signal }, (res) => {
      resolve({ code: res.statusCode, headers: res.headers, body: res });
    });
    r.on('error', reject);
    r.setTimeout(opts.timeoutMs || 60000, () => r.destroy(Object.assign(new Error('timeout'), { code: 'TIMEOUT' })));
    r.end(JSON.stringify(body));
  });
}
function req(url, { method = 'GET', headers = {}, body, timeoutMs = 60000 } = {}) {
  return new Promise((resolve, reject) => {
    const u = new URL(url); const mod = u.protocol === 'http:' ? http : https;
    const r = mod.request(u, { method, headers }, (res) => {
      res.on('error', reject);
      const chunks = []; let size = 0;
      res.on('data', (chunk) => {
        size += chunk.length;
        if (size > 1048576) res.destroy(Object.assign(new Error('DSH response exceeds 1 MiB'), { code: 'RESPONSE_TOO_LARGE' }));
        else chunks.push(chunk);
      });
      res.on('end', () => {
        const text = Buffer.concat(chunks).toString('utf8'); let json = null;
        try { json = JSON.parse(text); } catch {}
        resolve({ code: res.statusCode, headers: res.headers, json, text });
      });
    });
    r.on('error', reject);
    r.setTimeout(timeoutMs, () => r.destroy(Object.assign(new Error('timeout'), { code: 'TIMEOUT' })));
    r.end(body == null ? undefined : typeof body === 'string' ? body : JSON.stringify(body));
  });
}
// HTTP errors are classified inside realTransports.dsh.
// MCP stream decoding belongs to clients/cortrix.mjs, not the HTTP adapter.

export const realTransports = {
  dsh: { async send(method, url, token, body) {
    const headers = { 'Content-Type': 'application/json' }; if (token) headers.Authorization = 'Bearer ' + token;
    const r = await req(url, { method, headers, body });
    if (r.code < 200 || r.code >= 300) {
      const detail = r.json?.error ?? r.json?.detail ?? r.json;
      const serverCode = detail?.code ?? detail?.reason ?? detail?.message ?? r.json?.code ?? r.json?.reason
        ?? (typeof detail === 'string' ? detail : undefined);
      throw Object.assign(new Error('dsh HTTP ' + r.code), {
        code: r.code === 409 ? 'SESSION_CONFLICT' : 'HTTP_ERROR', httpStatus: r.code, serverCode, detail,
      });
    }
    return r.json;
  } },
  cortrix: { async post(endpoint, headers, body, opts) { return cortrixPost(endpoint, headers, body, opts); } },
  llm: { stream(url, headers, body, onEvent, opts = {}) {
    return new Promise((resolve, reject) => {
      const u = new URL(url); const mod = u.protocol === 'http:' ? http : https;
      const r = mod.request(u, { method: 'POST', headers, signal: opts.signal }, (res) => {
        res.on('error', reject);
        if (res.statusCode !== 200) { res.resume(); reject(Object.assign(new Error('llm HTTP ' + res.statusCode), { code: 'HTTP_ERROR', status: res.statusCode })); return; }
        let acc = ''; res.setEncoding('utf8');
        res.on('data', (c) => { acc += c; const { events, rest } = parseSseChunk(acc); acc = rest; for (const e of events) onEvent(e); });
        res.on('end', () => { if (acc.trim()) { const { events } = parseSseChunk(acc + '\n\n'); for (const e of events) onEvent(e); } resolve({ status: res.statusCode }); });
      });
      r.on('error', reject);
      // Keep connection setup independent from inactivity while reading the response.
      const deadline = setTimeout(() => r.destroy(Object.assign(new Error('connect timeout'), { code: 'CONNECT_TIMEOUT' })), opts.connectTimeoutMs ?? 15000);
      const connected = () => clearTimeout(deadline);
      r.once('close', connected);
      r.once('socket', (socket) => {
        if (!socket.connecting) connected();
        else socket.once(socket.encrypted ? 'secureConnect' : 'connect', connected);
      });
      r.setTimeout(opts.readTimeoutMs ?? 60000, () => r.destroy(Object.assign(new Error('read timeout'), { code: 'TIMEOUT' })));
      r.write(JSON.stringify(body)); r.end();
    });
  } },
  tts: { duplex(url, key, { onOpen, onMessage, signal }) {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(url, { headers: { Authorization: 'Bearer ' + key } });
      ws.binaryType = 'arraybuffer'; // R06: deliver binary as ArrayBuffer so Buffer.from(ev.data) is safe.
      const send = (s) => ws.send(s); const close = () => ws.close();
      ws.addEventListener('open', () => onOpen(send));
      ws.addEventListener('message', (ev) => { const data = typeof ev.data === 'string' ? ev.data : Buffer.from(ev.data); onMessage(data, send, close); });
      ws.addEventListener('error', (e) => reject(e.error || new Error('ws error')));
      ws.addEventListener('close', () => { signal?.removeEventListener('abort', close); resolve(); });
      if (signal?.aborted) close();
      else signal?.addEventListener('abort', close, { once: true });
    });
  } },
};

export function buildClients(config = {}, transports = realTransports) {
  const c = {};
  if (config.dsh) c.dsh = createDshClient({ ...config.dsh, transport: transports.dsh });
  if (config.cortrix) c.cortrix = createCortrixClient({ budgetMs: 15000, ...config.cortrix, transport: transports.cortrix });
  if (config.llm) c.llm = createLlmClient({ ...config.llm, transport: transports.llm });
  if (config.tts) c.tts = createTtsClient({ ...config.tts, transport: transports.tts });
  return c;
}
