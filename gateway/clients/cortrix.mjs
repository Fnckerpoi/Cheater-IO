// Streamable HTTP MCP adapter. Wire contract and fixtures are in CortrixClient.java
// and CortrixClientTest.java. Each instance owns its query session. Catalogs use
// independent sessions, just like listNamespaces in the Android client.

export const MCP_PROTOCOL_VERSION = '2025-03-26'; // proposed in initialize params (Java buildInitializePayload)
const ACCEPTED_PROTOCOL_VERSIONS = ['2025-03-26', '2024-11-05']; // Java negotiateProtocol validation
export const MAX_EVIDENCE_TOTAL_CHARS = 20000;
export const MAX_RESPONSE_BYTES = 1048576; // Java MAX_RESPONSE_BYTES (1 MiB)
export const QUERY_TOOL = 'cortrix_query';
export const LIST_NAMESPACES_TOOL = 'cortrix_list_namespaces';
const NAMESPACE_PAGE_SIZE = 100; // Java fetchNamespaces pageSize

const TIME_KEYS = ['updated', 'updated_at', 'created', 'created_at', 'timestamp', 'date', 'time', 'datetime', 'source_time', 'source_times', 'modified']; // Java findTimeField

function fail(code, message, extra) { return Object.assign(new Error(message), { code }, extra || {}); }
function isObj(v) { return v !== null && typeof v === 'object' && !Array.isArray(v); }
function optStr(v, d = '') { return v === undefined || v === null ? d : String(v); }
function lowerHeaders(h) { const out = {}; for (const k of Object.keys(h || {})) out[k.toLowerCase()] = h[k]; return out; }

export function buildInitialize(id = 1) {
  return { jsonrpc: '2.0', id, method: 'initialize', params: { protocolVersion: MCP_PROTOCOL_VERSION, capabilities: {}, clientInfo: { name: 'turboio-android', version: '1.0.0' } } };
}
export function buildQuery(id, query, namespaces, topK = 2) { // Java retrieve calls with topK=2
  const args = { query, top_k: topK, compact: true, rerank: false };
  if (Array.isArray(namespaces)) {
    const ns = namespaces.filter((n) => typeof n === 'string' && n.trim() !== '').map((n) => n.trim());
    if (ns.length) args.namespaces = ns;
  }
  return { jsonrpc: '2.0', id, method: 'tools/call', params: { name: QUERY_TOOL, arguments: args } };
}
export function buildListNamespaces(id, { limit = NAMESPACE_PAGE_SIZE, offset = 0 } = {}) {
  return { jsonrpc: '2.0', id, method: 'tools/call', params: { name: LIST_NAMESPACES_TOOL, arguments: { limit, offset } } };
}

function decodeJson(text) {
  try { return JSON.parse(text); }
  catch { throw fail('PROTOCOL_ERROR', 'cortrix invalid JSON'); }
}

// Preserve partial UTF-8 characters, lines and events across HTTP chunks. Only a
// blank line dispatches an event. Heartbeats, notices and other ids do not finish it.
function responseReader(id, sse) {
  const decoder = new TextDecoder();
  let pending = '';
  let data = [];
  let remaining = MAX_RESPONSE_BYTES;
  return {
    push(chunk) {
      const bytes = typeof chunk === 'string' ? Buffer.from(chunk) : chunk;
      const text = decoder.decode(bytes.subarray(0, remaining), { stream: true });
      remaining -= bytes.length;
      if (sse) {
        let start = 0;
        for (let end = text.indexOf('\n'); end >= 0; end = text.indexOf('\n', start)) {
          const line = (pending + text.slice(start, end)).replace(/\r$/, '');
          pending = '';
          start = end + 1;
          if (line.startsWith('data:')) data.push(line.slice(5).replace(/^ /, ''));
          if (!line && data.length) {
            const payload = data.join('\n');
            data = [];
            if (!payload) continue;
            const event = decodeJson(payload);
            if (!isObj(event)) throw fail('PROTOCOL_ERROR', 'cortrix invalid SSE event');
            if (event.id === id) return event;
          }
        }
        pending += text.slice(start);
      } else pending += text;
      if (remaining < 0) throw fail('PROTOCOL_ERROR', 'cortrix response exceeds 1MiB');
    },
    end() {
      if (sse) throw fail('PROTOCOL_ERROR', 'cortrix SSE ended before matching response');
      return decodeJson(pending + decoder.decode());
    },
  };
}

export function parseSseResponse(text, id) {
  const reader = responseReader(id, true);
  return reader.push(text) ?? reader.end();
}

async function readResponse(response, type, id) {
  const sse = type.toLowerCase().startsWith('text/event-stream');
  if (response.body?.[Symbol.asyncIterator]) {
    const reader = responseReader(id, sse);
    for await (const chunk of response.body) {
      const event = reader.push(chunk);
      if (event) return event;
    }
    return reader.end();
  }
  const { text, json } = response;
  if (typeof text === 'string' && (sse || (!type && /^(?:data:|:|event:)/m.test(text)))) return parseSseResponse(text, id);
  const raw = typeof text === 'string' && text ? text : JSON.stringify(json);
  if (!raw || Buffer.byteLength(raw) > MAX_RESPONSE_BYTES) throw fail('PROTOCOL_ERROR', 'cortrix missing or oversized response');
  return json ?? decodeJson(raw);
}

// --- Evidence parsing (Java parseEnvelope/extractStructuredData/parseData/parseRows) ---
function newCtx() { return { evidences: [], coverageRatio: 1.0, namespacesFailed: [], truncated: false, totalChars: 0, rowCount: 0, traceId: '' }; }

function extractStructuredData(obj, ctx) {
  if (!isObj(obj)) return;
  let sd = isObj(obj.structured_data) ? obj.structured_data : null;
  const meta = isObj(obj.meta) ? obj.meta : null;
  if (meta) {
    if (!sd && isObj(meta.structured_data)) sd = meta.structured_data;
    if (optStr(meta.trace_id)) ctx.traceId = optStr(meta.trace_id);
  }
  if (!sd) return;
  if (optStr(sd.trace_id)) ctx.traceId = optStr(sd.trace_id);
  if (sd.coverage_ratio !== undefined && sd.coverage_ratio !== null && Number.isFinite(Number(sd.coverage_ratio))) ctx.coverageRatio = Number(sd.coverage_ratio);
  if (Array.isArray(sd.namespaces_failed)) {
    for (const entry of sd.namespaces_failed) {
      let ns = '';
      if (isObj(entry)) {
        ns = optStr(entry.namespace);
        const ec = optStr(entry.error_code);
        if (ec) ns += (ns ? ':' : '') + ec;
      } else if (typeof entry === 'string') ns = entry;
      if (ns && !ctx.namespacesFailed.includes(ns)) ctx.namespacesFailed.push(ns);
    }
  }
}

function findTimeField(obj) {
  if (!isObj(obj)) return '';
  for (const k of TIME_KEYS) {
    if (k in obj && obj[k] !== undefined && obj[k] !== null) {
      const s = String(obj[k]).trim();
      if (s && s.toLowerCase() !== 'null') return s;
    }
  }
  return '';
}
function extractSourceTime(row) {
  if (!isObj(row)) return 'unknown';
  let t = findTimeField(row); if (t) return t;
  const meta = row.metadata;
  if (isObj(meta)) { t = findTimeField(meta); if (t) return t; }
  else if (typeof meta === 'string') {
    const s = meta.trim();
    if (s.startsWith('{') && s.endsWith('}')) { try { t = findTimeField(JSON.parse(s)); if (t) return t; } catch { /* ignored, Java parity */ } }
  }
  return 'unknown';
}

function parseRows(rows, ctx) {
  ctx.rowCount += rows.length;
  for (const row of rows) {
    if (!isObj(row) || !Array.isArray(row.evidence)) throw fail('PROTOCOL_ERROR', 'cortrix row missing evidence array');
    const sourceTimes = extractSourceTime(row);
    const metadata = row.metadata === undefined || row.metadata === null ? '' : (typeof row.metadata === 'string' ? row.metadata : JSON.stringify(row.metadata));
    const ns = optStr(row.namespace); const docId = optStr(row.doc_id); const sourcePath = optStr(row.source_path);
    const score = Number.isFinite(Number(row.score)) ? Number(row.score) : 0;
    for (const e of row.evidence) {
      if (!isObj(e)) throw fail('PROTOCOL_ERROR', 'cortrix invalid evidence');
      let text = optStr(e.text);
      if (!text.trim()) continue;
      let len = text.length;
      if (ctx.totalChars + len > MAX_EVIDENCE_TOTAL_CHARS) { // whole-item budget, Java parseRows
        ctx.truncated = true;
        if (ctx.evidences.length) return;
        text = text.slice(0, MAX_EVIDENCE_TOTAL_CHARS); len = text.length;
      }
      ctx.evidences.push({ namespace: ns, docId, sourcePath, metadata, score, kind: optStr(e.kind), text, sourceTimes });
      ctx.totalChars += len;
      if (ctx.truncated) return;
    }
  }
}

function parseData(value, ctx) {
  if (Array.isArray(value)) return parseRows(value, ctx);
  if (isObj(value)) {
    extractStructuredData(value, ctx);
    if (isObj(value.meta) && optStr(value.meta.category, 'success') !== 'success') throw fail('TOOL_ERROR', 'cortrix envelope category=' + optStr(value.meta.category));
    if ('data' in value) return parseData(value.data, ctx);
    if ('results' in value) return parseData(value.results, ctx);
    if ('evidence' in value) return parseRows([value], ctx);
    throw fail('PROTOCOL_ERROR', 'cortrix envelope has no data/results/evidence');
  }
  throw fail('PROTOCOL_ERROR', 'cortrix envelope is not object/array');
}

export function parseEnvelope(result) {
  if (!isObj(result)) throw fail('PROTOCOL_ERROR', 'cortrix missing result');
  if (result.isError === true) throw fail('TOOL_ERROR', 'cortrix tool reported isError');
  const ctx = newCtx();
  extractStructuredData(result, ctx);
  if ('structuredContent' in result) { parseData(result.structuredContent, ctx); return ctx; }
  if (!Array.isArray(result.content)) throw fail('PROTOCOL_ERROR', 'cortrix result has neither structuredContent nor content');
  for (const item of result.content) {
    if (!isObj(item)) throw fail('PROTOCOL_ERROR', 'cortrix invalid content');
    if (item.type !== 'text') continue;
    if (typeof item.text !== 'string') throw fail('PROTOCOL_ERROR', 'cortrix text content missing text');
    const value = decodeJson(item.text);
    parseData(value, ctx);
  }
  return ctx;
}

function retrievalResult(parsed) {
  const { evidences, coverageRatio, namespacesFailed, truncated, rowCount, traceId, totalChars } = parsed;
  const status = evidences.length ? 'HIT' : (coverageRatio === 0 && namespacesFailed.length ? 'TOOL_ERROR' : 'NO_MATCH');
  const content = evidences.map(({ text }) => ({ type: 'text', text }));
  return { status, evidences, coverageRatio, namespacesFailed, truncated, rowCount, traceId: traceId || null, content, evidenceChars: totalChars };
}

// Retain the standalone helper for callers supplying already flattened text items.
// Network responses always go through strict parseEnvelope validation.
export function capEvidence(result) {
  if (result?.structuredContent || result?.isError || result?.content?.some(item => /^\s*[\[{]/.test(item.text))) {
    return retrievalResult(parseEnvelope(result));
  }
  const ctx = newCtx();
  parseRows([{ evidence: result?.content ?? [] }], ctx);
  return retrievalResult(ctx);
}

const elapsed = start => Math.floor(performance.now() - start);
const timeout = () => fail('TIMEOUT', 'cortrix deadline exceeded');

// One monotonic deadline covers handshake, retries, pagination and response reads.
function exchange(budget) {
  const start = performance.now();
  const deadline = budget == null ? Infinity : start + Math.min(Number(budget), 86400000);
  return { start, deadline, warm: false, session: '', version: '', initMs: 0, listMs: 0, callMs: 0 };
}

// post(endpoint, headers, payload) may return buffered {json, text} or an open
// response {body: asyncIterable}. An optional signal lets transports abort in flight.
export function createCortrixClient({ endpoint, bearerToken, transport, trace, budgetMs } = {}) {
  const ep = optStr(endpoint).trim();
  const token = optStr(bearerToken);
  let cached = null; // { id, version } — Java SESSIONS keyed by endpoint+token (one instance per endpoint here)

  function traceResult(state, parsed, query, status) {
    if (!trace) return;
    try {
      const req = state.lastRequest;
      const querySent = !!(req && req.sent && req.toolName);
      const safeEndpoint = new URL(ep).origin;
      const diag = { endpoint: safeEndpoint, method: req ? req.method : null, query_sent: querySent };
      if (querySent) { diag.name = req.toolName; if (req.namespaces != null) diag.namespaces = req.namespaces; }
      const code = req && req.httpCode ? req.httpCode : null;
      diag.stage_http_code = code; diag.http_code = querySent ? code : null;
      diag.elapsed_ms = elapsed(state.start);
      diag.row_count = parsed ? parsed.rowCount : null;
      diag.coverage_ratio = parsed ? parsed.coverageRatio : null;
      diag.namespaces_failed = parsed ? parsed.namespacesFailed : [];
      let traceId = querySent ? req.traceId : null;
      if (parsed && parsed.traceId) traceId = parsed.traceId;
      diag.trace_id = traceId == null ? null : traceId;
      const text = JSON.stringify(diag, (_, value) => {
        if (typeof value !== 'string') return value;
        if (query) value = value.replaceAll(query, '[redacted]');
        return token ? value.replaceAll(token, '[redacted]') : value;
      });
      trace('hint mcp result=' + text);
      trace(`hint mcp warm=${state.warm} init_ms=${state.initMs} list_ms=${state.listMs} call_ms=${state.callMs} status=${status}`);
    } catch { /* tracing must never break retrieval (Java parity) */ }
  }

  async function post(state, payload) {
    const remaining = state.deadline - performance.now();
    if (!(remaining > 0)) throw timeout();
    const headers = { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' };
    if (token) headers.Authorization = 'Bearer ' + token;
    if (state.session) headers['Mcp-Session-Id'] = state.session;
    if (state.version) headers['MCP-Protocol-Version'] = state.version;
    const req = { method: payload.method, toolName: payload.params?.name, namespaces: payload.params?.arguments?.namespaces };
    state.lastRequest = req;
    const controller = new AbortController();
    let timer, response;
    async function send() {
      response = await transport.post(ep, headers, payload, { signal: controller.signal });
      if (controller.signal.aborted) { response.body?.destroy?.(); throw timeout(); }
      const h = lowerHeaders(response.headers);
      const code = response.code;
      Object.assign(req, { sent: true, httpCode: code, traceId: h['x-trace-id'] });
      if (code === 401 || code === 403) throw fail('AUTH_ERROR', 'cortrix auth rejected');
      if (payload.id === undefined) {
        if (![200, 202, 204].includes(code)) throw fail('TRANSPORT_ERROR', 'cortrix notification rejected');
        return;
      }
      if (code === 404 && state.session) throw fail('TRANSPORT_ERROR', 'cortrix session expired', { expired: true });
      if (code !== 200) throw fail('TRANSPORT_ERROR', 'cortrix HTTP ' + code);
      state.session = h['mcp-session-id'] ?? state.session;
      const json = await readResponse(response, optStr(h['content-type']), payload.id);
      if (!isObj(json) || json.jsonrpc !== '2.0' || json.id !== payload.id) throw fail('PROTOCOL_ERROR', 'cortrix protocol mismatch');
      if ('error' in json) throw fail('TOOL_ERROR', 'cortrix RPC error');
      if (!isObj(json.result)) throw fail('PROTOCOL_ERROR', 'cortrix missing result object');
      return json.result;
    }
    try {
      if (remaining === Infinity) return await send();
      const expiry = new Promise((_, reject) => {
        timer = setTimeout(() => { reject(timeout()); controller.abort(); }, Math.ceil(remaining));
      });
      const result = await Promise.race([send(), expiry]);
      if (performance.now() >= state.deadline) throw timeout();
      return result;
    } catch (e) {
      if (['AUTH_ERROR', 'TIMEOUT', 'TOOL_ERROR', 'PROTOCOL_ERROR', 'TRANSPORT_ERROR'].includes(e.code)) throw e;
      throw fail('TRANSPORT_ERROR', 'cortrix transport failure', { transportLevel: true });
    } finally {
      clearTimeout(timer);
      response?.body?.destroy?.();
    }
  }

  async function handshake(state, tool) {
    const initStart = performance.now();
    const init = await post(state, buildInitialize(1));
    if (!ACCEPTED_PROTOCOL_VERSIONS.includes(init.protocolVersion)) throw fail('PROTOCOL_ERROR', 'cortrix unsupported protocolVersion');
    state.version = init.protocolVersion;
    await post(state, { jsonrpc: '2.0', method: 'notifications/initialized' });
    state.initMs = elapsed(initStart);
    const listStart = performance.now();
    const list = await post(state, { jsonrpc: '2.0', id: 2, method: 'tools/list', params: {} });
    state.listMs = elapsed(listStart);
    if (!Array.isArray(list.tools)) throw fail('PROTOCOL_ERROR', 'cortrix tools/list missing tools');
    if (!list.tools.some(t => t?.name === tool)) {
      throw fail(tool === QUERY_TOOL ? 'PROTOCOL_ERROR' : 'TOOL_ERROR', 'cortrix server lacks ' + tool);
    }
  }

  async function call(state, query, namespaces, topK) {
    const callStart = performance.now();
    const result = await post(state, buildQuery(3, query, namespaces, topK));
    const parsed = parseEnvelope(result);
    state.callMs = elapsed(callStart);
    if (performance.now() >= state.deadline) throw timeout();
    const out = retrievalResult(parsed);
    out.elapsedMs = elapsed(state.start);
    return out;
  }

  async function query({ query, namespaces, topK = 2, budgetMs: perCallBudget } = {}) {
    if (!ep) throw fail('UNCONFIGURED', 'cortrix endpoint not configured');
    const text = optStr(query);
    if (!text.trim()) return { ...retrievalResult(newCtx()), status: 'NO_MATCH' };
    const state = exchange(perCallBudget ?? budgetMs);
    const session = cached;
    let result;
    try {
      if (session) {
        state.warm = true;
        state.session = session.id;
        state.version = session.version;
        try { result = await call(state, text, namespaces, topK); }
        catch (e) {
          if (!e.expired && !e.transportLevel) throw e;
          if (cached === session) cached = null;
          state.warm = false;
          state.session = state.version = '';
        }
      }
      if (!result) {
        await handshake(state, QUERY_TOOL);
        result = await call(state, text, namespaces, topK);
        cached = { id: state.session, version: state.version };
      }
      traceResult(state, result, text, result.status);
      return result;
    } catch (e) {
      traceResult(state, null, text, e.code);
      throw e;
    }
  }

  async function namespaces({ budgetMs: perCallBudget } = {}) {
    if (!ep) throw fail('UNCONFIGURED', 'cortrix endpoint not configured');
    const state = exchange(perCallBudget ?? budgetMs);
    await handshake(state, LIST_NAMESPACES_TOOL);
    const names = new Set();
    let offset = 0, id = 3;
    for (;;) {
      const result = await post(state, buildListNamespaces(id++, { limit: NAMESPACE_PAGE_SIZE, offset }));
      if (result.isError) throw fail('TOOL_ERROR', 'cortrix list_namespaces isError');
      let envelope = isObj(result.structuredContent) ? result.structuredContent : null;
      if (!envelope) {
        const item = Array.isArray(result.content) && result.content.find(item => item?.type === 'text');
        if (!item || typeof item.text !== 'string') throw fail('PROTOCOL_ERROR', 'cortrix namespaces envelope missing');
        envelope = decodeJson(item.text);
      }
      if (!isObj(envelope)) throw fail('PROTOCOL_ERROR', 'cortrix namespaces envelope not object');
      if (envelope.meta && optStr(envelope.meta.category, 'success') !== 'success') throw fail('TOOL_ERROR', 'cortrix namespaces category failure');
      const data = 'data' in envelope ? envelope.data : envelope;
      if (!isObj(data) || !Array.isArray(data.namespaces)) throw fail('PROTOCOL_ERROR', 'cortrix namespaces data missing');
      const previous = names.size;
      for (const row of data.namespaces) {
        const name = optStr(row?.namespace ?? row?.name).trim();
        if (!name) throw fail('PROTOCOL_ERROR', 'cortrix namespace row missing name');
        names.add(name);
      }
      offset += data.namespaces.length;
      const total = Number.isFinite(Number(data.total)) && data.total != null ? Number(data.total) : -1;
      if (total >= 0 ? offset >= total : data.namespaces.length < NAMESPACE_PAGE_SIZE) break;
      if (names.size === previous) throw fail('PROTOCOL_ERROR', 'cortrix namespaces pagination stalled');
    }
    const list = [...names];
    return { status: 'HIT', namespaces: list, content: [{ type: 'text', text: JSON.stringify(list) }] };
  }

  return { namespaces, query };
}
