// Cortrix contract test — Node port of android-addon/tests/CortrixClientTest.java fixtures.
// Self-contained mock transport (does NOT import gateway/backends/mock.mjs).
// Run: node gateway/tests/cortrix-contract.test.mjs  -> exit 0 + ALL PASS.
import { createCortrixClient, buildInitialize, buildQuery, buildListNamespaces, capEvidence, parseEnvelope, parseSseResponse, MCP_PROTOCOL_VERSION, MAX_EVIDENCE_TOTAL_CHARS, MAX_RESPONSE_BYTES, QUERY_TOOL, LIST_NAMESPACES_TOOL } from '../clients/cortrix.mjs';

let checks = 0;
function check(ok, why) { checks++; if (!ok) throw new Error('check failed: ' + why); }
function eq(a, b, why) { check(JSON.stringify(a) === JSON.stringify(b), why + ' (got ' + JSON.stringify(a) + ', want ' + JSON.stringify(b) + ')'); }
async function expectCode(promise, code, why) {
  try { await promise; } catch (e) { check(e.code === code, why + ' (got ' + e.code + ': ' + e.message + ')'); return; }
  throw new Error('check failed: ' + why + ' — expected throw ' + code + ', got success');
}

const DOCS = [{ namespace: 'kb', doc_id: 'd1', source_path: 'manual.md', metadata: { title: '说明' }, score: 0.9, evidence: [{ kind: 'parent', text: '中文\n引号"与中文' }] }];
const COLD = ['initialize', 'notifications/initialized', 'tools/list', 'tools/call'];

// Mock of the Java fixture HttpServer: records method sequence + wire params, soft-checks
// headers/args like CortrixClientTest.Server.handle (failure surfaced after each scenario).
function fixture(mode) {
  const methods = []; let wireParams = null; let calls = 0; let failure = null;
  const offsets = [];
  const record = (ok, why) => { if (!ok && !failure) failure = new Error('server-side: ' + why); };
  const ok = (body, extra) => { const text = JSON.stringify(body); return { code: 200, headers: { 'content-type': 'application/json', ...(extra || {}) }, json: body, text }; };
  const transport = { async post(endpoint, headers, body) {
    const method = body.method; methods.push(method);
    if (method === 'tools/call') wireParams = body.params;
    record(headers.Authorization === 'Bearer secret', 'bearer');
    record(String(headers.Accept).includes('text/event-stream'), 'Accept includes text/event-stream');
    record(headers['Content-Type'] === 'application/json', 'Content-Type');
    if (method === 'initialize') {
      record(body.params.protocolVersion === '2025-03-26', 'initialize proposes 2025-03-26');
      record(headers['MCP-Protocol-Version'] === undefined, 'initialize carries no negotiated version header');
    } else {
      record(headers['Mcp-Session-Id'] === 'session-test', 'Mcp-Session-Id reuse');
      record(headers['MCP-Protocol-Version'] === '2024-11-05', 'MCP-Protocol-Version = negotiated 2024-11-05');
    }
    if (mode === '401' || mode === '403' || mode === '500') return { code: Number(mode), headers: {}, json: null, text: '' };
    if (method === 'notifications/initialized') { record(!('id' in body), 'notification has no id'); return { code: 202, headers: {}, json: null, text: '' }; }
    if (method === 'initialize') {
      const r = ok({ jsonrpc: '2.0', id: body.id, result: { protocolVersion: mode === 'version' ? 'bad' : '2024-11-05' } });
      r.headers['mcp-session-id'] = 'session-test'; return r;
    }
    if (method === 'tools/list') {
      const tools = mode === 'missing' ? [] : mode === 'catalog' ? [{ name: 'cortrix_list_namespaces' }] : [{ name: 'cortrix_query' }];
      return ok({ jsonrpc: '2.0', id: body.id, result: { tools } }, { 'x-trace-id': 'list-trace' });
    }
    if (method === 'tools/call' && mode === 'catalog') {
      record(wireParams.name === 'cortrix_list_namespaces', 'catalog must not query docs');
      const offset = wireParams.arguments.offset; offsets.push(offset);
      record(wireParams.arguments.limit === 100, 'catalog page limit 100');
      const name = offset === 0 ? 'obsidian-experience' : 'obsidian-knowledge';
      const payload = { data: { namespaces: [{ namespace: name, name: 'display title' }], total: 2 }, meta: { category: 'success' } };
      const result = offset === 0 ? { structuredContent: payload } : { content: [{ type: 'text', text: JSON.stringify(payload) }] };
      return ok({ jsonrpc: '2.0', id: body.id, result });
    }
    if (method === 'tools/call') {
      calls++;
      if (mode === 'expire' && calls === 2) return { code: 404, headers: {}, json: null, text: '' };
      const args = wireParams.arguments;
      record(wireParams.name === 'cortrix_query', 'query tool name');
      record(args.query === '问题' || args.query === 'private-query', 'query text');
      record(args.rerank === false, 'rerank disabled');
      record(args.compact === true, 'compact true');
      if (mode === 'namespaces') eq(args.namespaces, ['ns1', 'ns2'], 'trimmed wire namespaces');
      if (mode === 'oversize') return { code: 200, headers: { 'content-type': 'application/json' }, json: null, text: 'x'.repeat(MAX_RESPONSE_BYTES + 1) };
      let data = DOCS;
      if (['empty', 'empty_zero_cov', 'structured_total_failure', 'structured_total_failure_text'].includes(mode)) data = [];
      if (mode === 'nosource') data = [{ evidence: [{ text: '事实' }] }];
      if (mode === 'structured_partial' || mode === 'structured_partial_obj') data = [{ namespace: 'kb', doc_id: 'd1', source_path: 'manual.md', metadata: { title: '说明', updated: '2026-11-04' }, score: 0.9, evidence: [{ kind: 'parent', text: '中文证据' }] }];
      if (mode === 'doc_timestamp') data = [{ namespace: 'kb', doc_id: 'd2', updated_at: '2026-11-02T10:00:00Z', source_path: 'doc2.md', metadata: { title: 'Doc2' }, score: 0.8, evidence: [{ kind: 'parent', text: '文档2事实' }] }];
      if (mode === 'huge') { const big = 'A'.repeat(6000); data = [0, 1, 2, 3, 4].map((k) => ({ namespace: 'kb', doc_id: 'd' + k, source_path: 'p' + k, metadata: { updated: '2026-11-01' }, score: 0.9, evidence: [{ kind: 'chunk', text: big }] })); }
      if (mode === 'huge_single') data = [{ namespace: 'kb', doc_id: 'd0', source_path: 'p0', evidence: [{ kind: 'chunk', text: 'B'.repeat(25000) }] }];
      if (mode === 'meta_string') data = [{ namespace: 'kb', doc_id: 'd1', source_path: 'manual.md', metadata: '{"updated":"2026-10-01"}', score: 0.9, evidence: [{ kind: 'parent', text: '事实' }] }];
      const failedArr = [];
      if (mode === 'structured_partial') failedArr.push('failed_ns');
      if (['structured_total_failure', 'structured_total_failure_text', 'structured_partial_obj'].includes(mode)) failedArr.push({ namespace: 'knowledge', error_code: 'CX_ERR_INDEX_CORRUPT' });
      const cov = mode === 'structured_partial' ? 0.75 : mode === 'structured_partial_obj' ? 0.5 : ['structured_total_failure', 'structured_total_failure_text', 'empty_zero_cov'].includes(mode) ? 0 : 1;
      const sd = { coverage_ratio: cov, namespaces_failed: failedArr };
      const metaObj = { category: 'success', retryable: false, structured_data: sd };
      if (mode === 'structured_total_failure' || mode === 'structured_total_failure_text') metaObj.trace_id = 'tr-total-fail';
      if (mode === 'structured_total_failure') sd.trace_id = 'tr-structured';
      if (mode === 'structured_partial_obj') metaObj.trace_id = 'tr-partial';
      const envelope = { data: { results: data, meta: {} }, meta: metaObj };
      const useStructured = ['structured', 'structured_partial', 'structured_total_failure', 'structured_partial_obj', 'empty_zero_cov'].includes(mode);
      let result = useStructured ? { structuredContent: envelope } : { content: [{ type: 'text', text: JSON.stringify(mode === 'bare' ? data : envelope) }] };
      if (mode === 'tool') result.isError = true;
      if (mode === 'malformed') return { code: 200, headers: { 'content-type': 'application/json' }, json: null, text: 'oops' };
      let response = { jsonrpc: '2.0', id: mode === 'id' ? 99 : body.id, result };
      if (mode === 'rpc') response = { jsonrpc: '2.0', id: body.id, error: { code: -1, message: 'error' } };
      if (mode === 'sse') {
        // Java fixture: heartbeat + notice + wrong-id event BEFORE the matching response, then
        // the connection lingers 1500ms. Here an unterminated trailing event proves the client
        // returns at the FIRST complete matching event without whole-body JSON.parse or EOF.
        const sse = ': heartbeat\n\ndata: {"jsonrpc":"2.0","method":"notice"}\n\ndata: {"jsonrpc":"2.0","id":88,"result":{}}\n\ndata: ' + JSON.stringify(response) + '\n\ndata: {"jsonrpc":"2.0","id":3,"result":{"unterminated":';
        return { code: 200, headers: { 'content-type': 'text/event-stream' }, json: null, text: sse };
      }
      return ok(response, mode === 'header_trace' ? { 'x-trace-id': 'tr-http-hdr' } : {});
    }
    return ok({ jsonrpc: '2.0', id: body.id, error: { message: 'unknown tool' } });
  } };
  return { transport, methods, offsets, get wireParams() { return wireParams; }, get failure() { return failure; } };
}

function client(f, extra = {}) { return createCortrixClient({ endpoint: 'http://127.0.0.1:9/mcp', bearerToken: 'secret', transport: f.transport, ...extra }); }
function noFailure(f) { if (f.failure) throw f.failure; }

const scenarios = [];
const scenario = (name, fn) => scenarios.push([name, fn]);

// --- catalog: pagination + lifecycle (Java main: catalog block) ---
scenario('catalog namespaces pagination + lifecycle', async () => {
  const f = fixture('catalog');
  const r = await client(f).namespaces();
  eq(r.namespaces, ['obsidian-experience', 'obsidian-knowledge'], 'catalog ids from both pages');
  eq(f.methods, ['initialize', 'notifications/initialized', 'tools/list', 'tools/call', 'tools/call'], 'catalog lifecycle');
  eq(f.offsets, [0, 1], 'limit/offset pagination advances by row count');
  check(Array.isArray(r.content) && r.content.length > 0, 'catalog keeps content for gateway compat');
  noFailure(f);
});
scenario('catalog tool missing -> TOOL_ERROR', async () => {
  const f = fixture('normal');
  await expectCode(client(f).namespaces(), 'TOOL_ERROR', 'missing catalog tool');
  noFailure(f);
});

// --- normal/bare/structured/sse HIT + unicode + sequence (Java main loop) ---
for (const mode of ['normal', 'bare', 'structured', 'sse']) {
  scenario(mode + ' HIT unicode + cold sequence', async () => {
    const f = fixture(mode);
    const r = await client(f).query({ query: '问题' });
    check(r.status === 'HIT', mode + ' HIT');
    eq(r.evidences[0].text, '中文\n引号"与中文', mode + ' unicode/escaping');
    eq(r.evidences[0].sourcePath, 'manual.md', mode + ' source');
    eq(r.evidences[0].namespace, 'kb', mode + ' namespace');
    eq(r.evidences[0].docId, 'd1', mode + ' docId');
    eq(r.evidences[0].kind, 'parent', mode + ' kind');
    check(r.evidences[0].score === 0.9, mode + ' score');
    eq(r.evidences[0].sourceTimes, 'unknown', mode + ' missing timestamp -> unknown');
    check(r.coverageRatio === 1, mode + ' default coverage 1');
    eq(r.namespacesFailed, [], mode + ' no failures');
    check(r.truncated === false, mode + ' not truncated');
    eq(f.methods, COLD, mode + ' cold sequence');
    check(f.wireParams.arguments.top_k === 2, mode + ' default topK=2 (Java retrieve)');
    check(r.evidenceChars > 0 && r.content[0].text === r.evidences[0].text, mode + ' content/evidenceChars');
    noFailure(f);
  });
}

// --- error statuses (Java errors table) ---
for (const [mode, code] of [['401', 'AUTH_ERROR'], ['403', 'AUTH_ERROR'], ['500', 'TRANSPORT_ERROR'], ['id', 'PROTOCOL_ERROR'], ['version', 'PROTOCOL_ERROR'], ['missing', 'PROTOCOL_ERROR'], ['malformed', 'PROTOCOL_ERROR'], ['rpc', 'TOOL_ERROR'], ['tool', 'TOOL_ERROR']]) {
  scenario(mode + ' -> ' + code, async () => {
    const f = fixture(mode);
    await expectCode(client(f).query({ query: '问题' }), code, mode);
    noFailure(f);
  });
}
scenario('empty -> NO_MATCH', async () => {
  const f = fixture('empty');
  const r = await client(f).query({ query: '问题' });
  check(r.status === 'NO_MATCH', 'empty NO_MATCH'); eq(r.evidences, [], 'empty evidences');
  noFailure(f);
});
scenario('empty_zero_cov -> NO_MATCH (no failures)', async () => {
  const f = fixture('empty_zero_cov');
  const r = await client(f).query({ query: '问题' });
  check(r.status === 'NO_MATCH', 'zero coverage without failures is NO_MATCH');
  check(r.coverageRatio === 0, 'coverage 0 preserved');
  noFailure(f);
});
scenario('blank query -> NO_MATCH without network', async () => {
  const f = fixture('normal');
  const r = await client(f).query({ query: '   ' });
  check(r.status === 'NO_MATCH', 'blank query NO_MATCH'); eq(f.methods, [], 'no wire traffic');
});

// --- evidence details ---
scenario('nosource: evidence without invented source', async () => {
  const f = fixture('nosource');
  const r = await client(f).query({ query: '问题' });
  check(r.status === 'HIT', 'nosource HIT');
  eq(r.evidences[0].sourcePath, '', 'no invented sourcePath'); eq(r.evidences[0].docId, '', 'no invented docId');
  noFailure(f);
});
scenario('structured_partial: coverage/failures/updated', async () => {
  const f = fixture('structured_partial');
  const r = await client(f).query({ query: '问题' });
  check(r.status === 'HIT', 'partial HIT');
  check(Math.abs(r.coverageRatio - 0.75) < 1e-9, 'coverage 0.75');
  eq(r.namespacesFailed, ['failed_ns'], 'string failure entry');
  eq(r.evidences[0].sourceTimes, '2026-11-04', 'metadata.updated');
  check(r.truncated === false, 'not truncated');
  noFailure(f);
});
for (const mode of ['structured_total_failure', 'structured_total_failure_text']) {
  scenario(mode + ' -> TOOL_ERROR with details', async () => {
    const f = fixture(mode);
    const r = await client(f).query({ query: '问题' });
    check(r.status === 'TOOL_ERROR', mode + ' TOOL_ERROR');
    check(r.coverageRatio === 0, mode + ' coverage 0');
    eq(r.namespacesFailed, ['knowledge:CX_ERR_INDEX_CORRUPT'], mode + ' ns:error_code');
    eq(r.traceId, mode === 'structured_total_failure' ? 'tr-structured' : 'tr-total-fail', mode + ' trace id precedence');
    noFailure(f);
  });
}
scenario('structured_partial_obj retains HIT', async () => {
  const f = fixture('structured_partial_obj');
  const r = await client(f).query({ query: '问题' });
  check(r.status === 'HIT' && r.evidences.length === 1 && r.coverageRatio === 0.5, 'partial obj HIT cov 0.5');
  eq(r.namespacesFailed, ['knowledge:CX_ERR_INDEX_CORRUPT'], 'object failure entry');
  noFailure(f);
});
scenario('doc_timestamp: top-level updated_at', async () => {
  const f = fixture('doc_timestamp');
  const r = await client(f).query({ query: '问题' });
  check(r.status === 'HIT', 'doc_timestamp HIT');
  eq(r.evidences[0].sourceTimes, '2026-11-02T10:00:00Z', 'doc-level updated_at');
  noFailure(f);
});
scenario('metadata JSON-string timestamp', async () => {
  const f = fixture('meta_string');
  const r = await client(f).query({ query: '问题' });
  eq(r.evidences[0].sourceTimes, '2026-10-01', 'metadata string parsed for updated');
  noFailure(f);
});

// --- 20000-char whole-item budget (Java huge fixture: 5*6000 -> keep 3) ---
scenario('huge: whole-item truncation 3x6000=18000', async () => {
  const f = fixture('huge');
  const r = await client(f).query({ query: '问题' });
  check(r.status === 'HIT', 'huge HIT');
  check(r.truncated === true, 'truncated flag');
  eq(r.evidences.length, 3, '3 whole items (4th would exceed 20000)');
  let total = 0; for (const ev of r.evidences) { check(ev.text.length === 6000, 'item preserved whole'); total += ev.text.length; }
  check(total <= MAX_EVIDENCE_TOTAL_CHARS, 'total within 20000');
  check(r.evidenceChars === 18000, 'evidenceChars 18000');
  eq(r.rowCount, 5, 'rowCount counts all rows');
  noFailure(f);
});
scenario('huge_single: first oversized item sliced to 20000', async () => {
  const f = fixture('huge_single');
  const r = await client(f).query({ query: '问题' });
  check(r.truncated === true && r.evidences.length === 1, 'single item truncated');
  check(r.evidences[0].text.length === MAX_EVIDENCE_TOTAL_CHARS, 'sliced to 20000');
  noFailure(f);
});

// --- namespaces argument wiring + topK override ---
scenario('namespaces trimmed on wire + topK override', async () => {
  const f = fixture('namespaces');
  const r = await client(f).query({ query: '问题', namespaces: [' ns1 ', ' ', 'ns2'], topK: 5 });
  check(r.status === 'HIT', 'namespaces HIT');
  eq(f.wireParams.arguments.namespaces, ['ns1', 'ns2'], 'trimmed namespaces');
  check(f.wireParams.arguments.top_k === 5, 'topK override');
  noFailure(f);
});
scenario('omitted namespaces stay off the wire', async () => {
  const f = fixture('normal');
  await client(f).query({ query: '问题' });
  check(!('namespaces' in f.wireParams.arguments), 'no namespaces key when omitted');
  noFailure(f);
});

// --- warm reuse + expiry (Java session blocks) ---
scenario('warm session reuses tools/call only', async () => {
  const f = fixture('normal'); const stages = [];
  const c = client(f, { trace: (ev) => stages.push(ev) });
  const first = await c.query({ query: '问题' }); check(first.status === 'HIT', 'first HIT');
  const second = await c.query({ query: '问题' }); check(second.status === 'HIT', 'second HIT');
  eq(f.methods, [...COLD, 'tools/call'], 'warm sequence');
  check(stages.some((s) => s.includes('warm=false') && s.includes('call_ms=')), 'cold stage trace');
  check(stages.some((s) => s.includes('warm=true')), 'warm stage trace');
  noFailure(f);
});
scenario('expire: 404 re-handshakes once and retries', async () => {
  const f = fixture('expire');
  const c = client(f);
  const first = await c.query({ query: '问题' }); check(first.status === 'HIT', 'expire setup HIT');
  const retried = await c.query({ query: '问题' }); check(retried.status === 'HIT', '404 retry HIT');
  eq(f.methods, [...COLD, 'tools/call', ...COLD], 'expire sequence');
  noFailure(f);
});

// --- 1 MiB response cap ---
scenario('oversize body -> PROTOCOL_ERROR (1MiB cap)', async () => {
  const f = fixture('oversize');
  await expectCode(client(f).query({ query: '问题' }), 'PROTOCOL_ERROR', '1MiB cap');
  noFailure(f);
});

// --- deadline budget (cooperative, between stages) ---
scenario('budgetMs exceeded -> TIMEOUT', async () => {
  const slow = { async post() { await new Promise((r) => setTimeout(r, 40)); return { code: 200, headers: {}, json: { jsonrpc: '2.0', id: 1, result: { protocolVersion: '2024-11-05' } }, text: '{}' }; } };
  const c = createCortrixClient({ endpoint: 'http://x/mcp', bearerToken: 'secret', transport: slow, budgetMs: 1 });
  await expectCode(c.query({ query: '问题' }), 'TIMEOUT', 'monotonic budget between stages');
});

// --- diagnostics: trace ids + redaction (Java trace blocks) ---
scenario('diagnostic trace: failure details + redaction', async () => {
  const f = fixture('structured_total_failure'); const logs = [];
  const c = createCortrixClient({ endpoint: 'http://127.0.0.1:9/mcp?token=private-secret', bearerToken: 'secret', transport: f.transport, trace: (ev) => logs.push(ev) });
  await c.query({ query: 'private-query', namespaces: ['  knowledge ', ' '] });
  const log = logs.join('\n');
  const diagLine = logs.find((l) => l.startsWith('hint mcp result='));
  check(!!diagLine, 'diagnostic emitted');
  const diag = JSON.parse(diagLine.slice('hint mcp result='.length));
  check(diag.query_sent === true && diag.name === 'cortrix_query', 'wire tool name in diag');
  eq(diag.namespaces, ['knowledge'], 'wire namespaces in diag');
  check(log.includes('tr-structured') && log.includes('CX_ERR_INDEX_CORRUPT') && log.includes('knowledge'), 'failure details in trace');
  for (const k of ['http_code', 'elapsed_ms', 'row_count', 'coverage_ratio']) check(k in diag, 'diag field ' + k);
  check(!log.includes('private-query') && !log.includes('private-secret'), 'query/secret redacted');
  noFailure(f);
});
scenario('header X-Trace-Id reaches diagnostic', async () => {
  const f = fixture('header_trace'); const logs = [];
  await client(f, { trace: (ev) => logs.push(ev) }).query({ query: '问题' });
  const diag = JSON.parse(logs.find((l) => l.startsWith('hint mcp result=')).slice('hint mcp result='.length));
  eq(diag.trace_id, 'tr-http-hdr', 'HTTP trace id');
  check(!('namespaces' in diag), 'omitted namespaces not in diag');
  noFailure(f);
});
scenario('discovery trace id does not leak into query', async () => {
  const f = fixture('bare'); const logs = [];
  await client(f, { trace: (ev) => logs.push(ev) }).query({ query: '问题' });
  const diag = JSON.parse(logs.find((l) => l.startsWith('hint mcp result=')).slice('hint mcp result='.length));
  check(diag.trace_id === null, 'list-trace must not carry into query');
  noFailure(f);
});

// --- pure builders / capEvidence / SSE unit checks ---
scenario('builder exports match Java payloads', async () => {
  const init = buildInitialize(1);
  eq(init.params, { protocolVersion: MCP_PROTOCOL_VERSION, capabilities: {}, clientInfo: { name: 'turboio-android', version: '1.0.0' } }, 'initialize params');
  const q = buildQuery(3, '问题', null, 2);
  eq(q.params, { name: QUERY_TOOL, arguments: { query: '问题', top_k: 2, compact: true, rerank: false } }, 'query params');
  const ln = buildListNamespaces(3, { limit: 100, offset: 0 });
  eq(ln.params, { name: LIST_NAMESPACES_TOOL, arguments: { limit: 100, offset: 0 } }, 'list namespaces params');
  const capped = capEvidence({ content: [{ type: 'text', text: 'A'.repeat(6000) }, { type: 'text', text: 'B'.repeat(6000) }, { type: 'text', text: 'C'.repeat(6000) }, { type: 'text', text: 'D'.repeat(6000) }] });
  check(capped.content.length === 3 && capped.evidenceChars === 18000 && capped.truncated === true, 'capEvidence whole-item budget');
  const parsed = parseEnvelope({ structuredContent: { data: { results: DOCS } } });
  check(parsed.evidences.length === 1, 'parseEnvelope structured GEN results');
  const sse = parseSseResponse('data: {"jsonrpc":"2.0","id":88,"result":{}}\n\ndata: {"jsonrpc":"2.0","id":3,"result":{"ok":true}}\n\ntrailing garbage', 3);
  check(sse.result.ok === true, 'parseSseResponse first matching id');
});

scenario('streaming SSE returns on matching event before EOF', async () => {
  const f = fixture('normal');
  const original = f.transport.post;
  let eofRequested = false, destroyed = false;
  f.transport.post = async (endpoint, headers, payload) => {
    const r = await original(endpoint, headers, payload);
    if (payload.method !== 'tools/call') return r;
    const prefix = ': heartbeat\r\n\r\ndata: {"id":88}\r\n\r\ndata: {\r\ndata: ';
    const bytes = Buffer.from(prefix + r.text.slice(1) + '\r\n\r\n');
    const body = {
      async *[Symbol.asyncIterator]() {
        // Split both CRLF and multibyte Chinese characters across chunks.
        for (const byte of bytes) yield Uint8Array.of(byte);
        eofRequested = true;
        throw new Error('client waited for EOF');
      },
      destroy() { destroyed = true; },
    };
    return { code: 200, headers: { 'Content-Type': 'text/event-stream; charset=utf-8' }, body };
  };
  const r = await client(f).query({ query: '问题' });
  eq(r.evidences[0].text, DOCS[0].evidence[0].text, 'streamed unicode');
  check(!eofRequested && destroyed, 'stop consuming and close stream');
  noFailure(f);
});

for (const method of ['tools/list', 'tools/call']) {
  scenario('strict ' + method + ' rejects unsupported discovery or raw evidence', async () => {
    const f = fixture('normal');
    const original = f.transport.post;
    f.transport.post = async (endpoint, headers, payload) => {
      const r = await original(endpoint, headers, payload);
      if (payload.method !== method) return r;
      const failure = method === 'tools/list' ? { error: { code: -32601, message: 'unknown method' } }
        : { result: { content: [{ type: 'text', text: 'unwrapped evidence' }] } };
      return { code: 200, headers: {}, json: { jsonrpc: '2.0', id: payload.id, ...failure } };
    };
    await expectCode(client(f).query({ query: '问题' }), method === 'tools/list' ? 'TOOL_ERROR' : 'PROTOCOL_ERROR', method);
    eq(f.methods, COLD.slice(0, COLD.indexOf(method) + 1), 'no compatibility retry');
    noFailure(f);
  });
}

scenario('repeated 404 stops after one fresh handshake', async () => {
  const f = fixture('normal');
  const original = f.transport.post;
  let calls = 0;
  f.transport.post = async (endpoint, headers, payload) => {
    const r = await original(endpoint, headers, payload);
    return payload.method === 'tools/call' && ++calls > 1 ? { code: 404, headers: {} } : r;
  };
  const c = client(f);
  await c.query({ query: '问题' });
  await expectCode(c.query({ query: '问题' }), 'TRANSPORT_ERROR', 'second expiry');
  eq(f.methods, [...COLD, 'tools/call', ...COLD], 'only one handshake retry');
  f.transport.post = original;
  await c.query({ query: '问题' });
  eq(f.methods.slice(-4), COLD, 'failed retry is not cached');
  noFailure(f);
});

scenario('SSE stream rejects oversized UTF-8 body before EOF', async () => {
  const f = fixture('normal');
  const original = f.transport.post;
  let destroyed = false, eofRequested = false;
  f.transport.post = async (endpoint, headers, payload) => {
    const r = await original(endpoint, headers, payload);
    if (payload.method !== 'tools/call') return r;
    const body = {
      async *[Symbol.asyncIterator]() {
        const chunk = Buffer.from('中'.repeat(131072));
        yield chunk; yield chunk; yield chunk;
        eofRequested = true;
      },
      destroy() { destroyed = true; },
    };
    return { code: 200, headers: { 'content-type': 'text/event-stream' }, body };
  };
  await expectCode(client(f).query({ query: '问题' }), 'PROTOCOL_ERROR', '1MiB counts bytes');
  check(!eofRequested && destroyed, 'stop at byte limit');
  noFailure(f);
});

scenario('warm stale socket retries once', async () => {
  const f = fixture('normal');
  const original = f.transport.post;
  let calls = 0;
  f.transport.post = async (endpoint, headers, payload) => {
    const r = await original(endpoint, headers, payload);
    if (payload.method === 'tools/call' && ++calls === 2) throw new Error('socket closed');
    return r;
  };
  const c = client(f);
  await c.query({ query: '问题' });
  const result = await c.query({ query: '问题' });
  eq(result.status, 'HIT', 'recovered stale connection');
  eq(f.methods, [...COLD, 'tools/call', ...COLD], 'warm socket retry');
  noFailure(f);
});

scenario('deadline aborts pending HTTP request', async () => {
  let signal;
  const transport = { post(endpoint, headers, payload, opts) {
    signal = opts.signal;
    return new Promise(() => {});
  } };
  await expectCode(client({ transport }, { budgetMs: 30 }).query({ query: '问题' }), 'TIMEOUT', 'in-flight timeout');
  check(signal.aborted, 'HTTP abort signal');
});

// --- runner ---
const failed = [];
for (const [name, fn] of scenarios) {
  try { await fn(); console.log('PASS ' + name); }
  catch (e) { failed.push(name); console.log('FAIL ' + name + ' :: ' + (e && e.message)); }
}
if (failed.length) { console.log('cortrix-contract.test.mjs: ' + failed.length + ' FAILED (' + checks + ' checks run)'); process.exit(1); }
console.log('cortrix-contract.test.mjs: ALL PASS (' + scenarios.length + ' scenarios, ' + checks + ' checks)');
