// DSH gateway adapter contract test — fixtures ported from android-addon/tests/DshClientTest.java
// (authoritative Java wire contract). Self-contained mock transport; no dependency on backends/mock.mjs.
// Run: node gateway/tests/dsh-contract.test.mjs  (expects exit 0 + 'PASS').
import assert from 'node:assert/strict';
import {
  createDshClient, MAX_TASK_LENGTH, MAX_ANSWER_LENGTH, normalizeBaseUrl, validateTask,
  truncateAnswer, extractLatestAssistant, extractSessionId, extractRuntimeState,
  validSelection, validBinding, validateSessionId, evaluateSessionStatus, normalizeAlias,
} from '../clients/dsh.mjs';

let checks = 0;
const ok = (b, msg) => { assert.ok(b, msg); checks++; };
const eq = (a, b, msg) => { assert.deepStrictEqual(a, b, msg); checks++; };
async function throwsCode(fn, code, msg) {
  try { await fn(); } catch (e) { assert.equal(e.code, code, (msg || '') + ' expected ' + code + ' got ' + e.code + ' (' + e.message + ')'); checks++; return e; }
  throw new Error((msg || '') + ' expected throw ' + code + ' but call succeeded');
}

// ---- Java test fixtures (DshClientTest.java:21-25) ----
const MODEL = 'dsh:model:WyJtYWdwaWUiLCJncm91cC9zbWFydC1zcGxpdCIsbnVsbF0';
const PERM = 'dsh:permission:cmVhZC1vbmx5';
const BINDING = { connectorId: 'c', projectId: 'p', runtimeId: 'r', model: MODEL, permission: PERM };
const BASE = 'https://example.com/';
const TOKEN = 'fixture-token';
const user = (id) => ({ role: 'user', type: 'message', source: { clientMessageId: id } });
const answer = (status, content = 'result') => ({ role: 'assistant', type: 'message', status, content });
const stateOf = (sid, status = 'idle') => ({ state: { sessionId: sid, runtimeId: 'r', status } });
const tlOf = (sid, items, hasMore = false) => ({ sessionId: sid, items, hasMore });
const conflict = (serverCode) => Object.assign(new Error('session conflict'), { code: 'SESSION_CONFLICT', httpStatus: 409, serverCode });
const MSG_UUID = /^msg_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

function recordingTransport(handler) {
  const calls = [];
  return { calls, async send(method, url, token, body) { calls.push({ method, url, token, body }); return handler(method, url, token, body); } };
}
function mkClient(handler, extra = {}) {
  const t = recordingTransport(handler);
  const client = createDshClient({ baseUrl: BASE, token: TOKEN, targets: [], transport: t, ...extra });
  return { client, t };
}
// Standard Java-shaped backend: create -> {data:{sessionId}}, state/timeline bound to the session,
// timeline built from every clientMessageId posted so far (multi-turn attribution).
function javaHandler({ sid = 'S1', createResp = { data: { sessionId: sid } }, runtime = 'idle', perTurn = (id) => [user(id), answer('done', 'answer-' + id)] } = {}) {
  const msgIds = [];
  const handler = (method, url, token, body) => {
    if (method === 'POST' && url.endsWith('/create-and-start')) { msgIds.push(body.clientMessageId); return createResp; }
    if (method === 'POST' && url.includes('/runtime/messages')) { msgIds.push(body.clientMessageId); return { data: { sessionId: sid } }; }
    if (method === 'POST' && url.endsWith('/takeover')) return {};
    if (method === 'GET' && url.includes('/runtime/state')) return stateOf(sid, runtime);
    if (method === 'GET' && url.includes('/timeline')) return tlOf(sid, msgIds.flatMap(perTurn));
    throw new Error('unexpected url ' + url);
  };
  handler.msgIds = msgIds;
  return handler;
}

// ---- 1. pure helpers vs Java fixtures ----
eq(MAX_TASK_LENGTH, 500); eq(MAX_ANSWER_LENGTH, 2000);
eq(normalizeBaseUrl('https://EXAMPLE.com/'), 'https://example.com');
for (const bad of ['http://example.com', 'https://u:p@example.com', 'https://example.com/api', 'https://example.com?a', 'https://example.com#b', '', null])
  eq(normalizeBaseUrl(bad), null, 'reject ' + bad);
ok(validSelection(MODEL, true)); ok(validSelection(PERM, false));
for (const bad of ['model', 'dsh:model:@@', 'dsh:model:W10', 'dsh:model:WyJhIiwiYiIsbnVsbF0=']) ok(!validSelection(bad, true), 'reject ' + bad);
ok(!validSelection('read-only', false));
ok(!validBinding('https://example.com', '', 'p', 'r', MODEL, PERM));
ok(validBinding(BASE, 'c', 'p', 'r', MODEL, PERM));
eq(validateTask(42), 'invalid_task_type');
eq(validateTask('a'), 'invalid_task_length');
eq(validateTask('x'.repeat(501)), 'invalid_task_length');
eq(validateTask('a\nb'), 'invalid_task_length');
eq(validateTask('  ab  '), null); // trim-first length check (Java 235-236)
eq(validateTask('leak secret', ['secret']), 'secret_leak');
eq(validateTask('sk-abc123'), 'secret_pattern');
eq(validateTask('Bearer abc'), 'secret_pattern');
eq(validateTask('token is ' + TOKEN, [TOKEN]), 'secret_leak');
eq(truncateAnswer('x'.repeat(2500)).length, 2000);
eq(truncateAnswer(null), '');
eq(extractSessionId({ data: { sessionId: 'S1' } }), 'S1'); // DshClientTest.java:124 fixture
eq(extractSessionId({ session: { id: 'S2' } }), 'S2');
eq(extractSessionId({ data: { session: { sessionId: 'S3' } } }), 'S3');
eq(extractSessionId({ sessionId: 'S4' }), 'S4');
eq(extractSessionId({ data: { id: 'S5' } }), 'S5');
eq(extractSessionId({}), '');
eq(extractRuntimeState({ state: 'idle' }), 'idle');
eq(extractRuntimeState({ data: { state: { status: 'Running' } } }), 'running');
eq(extractLatestAssistant({ items: [{ role: 'assistant', content: [{ text: 'part1' }, { text: 'part2' }] }] }), 'part1part2');
eq(validateSessionId(' S1 '), 'S1');
assert.throws(() => validateSessionId('../evil'), (e) => e.code === 'INVALID_SESSION_ID'); checks++;
eq(normalizeAlias('  Office\u00a0PC '), 'office pc');
eq(normalizeAlias('bad\u0000alias'), '');

// ---- 2. create path: full binding body, msg_ UUID, nested data.sessionId, attributed answer ----
{
  const h = javaHandler();
  const { client, t } = mkClient(h);
  const out = await client.dispatch({ task: 'check build one', config: BINDING });
  eq(out.status, 'submitted'); eq(out.mode, 'created'); eq(out.sessionId, 'S1');
  ok(MSG_UUID.test(out.clientMessageId), 'msg_+UUID format, got ' + out.clientMessageId);
  eq(out.taskId, out.clientMessageId);
  eq(out.delivery, 'confirmed'); eq(out.answer, 'answer-' + h.msgIds[0]);
  const posts = t.calls.filter((c) => c.method === 'POST');
  eq(posts.length, 1);
  eq(posts[0].url, 'https://example.com/api/v2/sessions/create-and-start');
  eq(posts[0].body, { connectorId: 'c', projectId: 'p', runtime: 'dsh', runtimeId: 'r', content: 'check build one', selections: { model: MODEL, permission: PERM }, clientMessageId: h.msgIds[0] });
  eq(posts[0].token, TOKEN);
  // trim-before-send (Java validateTask returns trimmed task)
  const out2 = await client.dispatch({ task: '  check build two  ', config: BINDING });
  eq(t.calls.filter((c) => c.method === 'POST')[1].body.content, 'check build two');
  eq(out2.mode, 'continued');
}

// ---- 3. continuation: minimal body + THIS-turn attribution (never the previous answer) ----
{
  const h = javaHandler();
  const { client, t } = mkClient(h);
  const one = await client.dispatch({ task: 'check build one', config: BINDING });
  const two = await client.dispatch({ task: 'check build two', config: BINDING });
  eq(two.mode, 'continued'); eq(two.sessionId, 'S1');
  const posts = t.calls.filter((c) => c.method === 'POST');
  eq(posts.length, 2);
  eq(posts[1].url, 'https://example.com/api/v2/sessions/S1/runtime/messages');
  eq(posts[1].body, { content: 'check build two', clientMessageId: h.msgIds[1] }); // Java 291-292: ONLY content+clientMessageId
  ok(!('connectorId' in posts[1].body) && !('projectId' in posts[1].body) && !('selections' in posts[1].body));
  ok(MSG_UUID.test(h.msgIds[1]) && h.msgIds[1] !== h.msgIds[0]);
  eq(two.answer, 'answer-' + h.msgIds[1]);
  ok(two.answer !== 'answer-' + h.msgIds[0], 'must not return the previous turn answer');
  eq(two.delivery, 'confirmed');
  eq(one.answer, 'answer-' + h.msgIds[0]);
}

// ---- 4. attribution negatives: foreign/missing clientMessageId, later user turn ----
{
  const st = stateOf('s');
  const ev = (items, more = false, latest = true) => evaluateSessionStatus('s', 'msg_current', st, tlOf('s', items, more), latest);
  eq(ev([user('msg_other'), answer('done')]).status, 'unknown'); // Java test:44
  eq(ev([user('msg_current'), answer('done'), user('msg_next'), answer('done')]).status, 'unknown'); // Java test:45
  eq(ev([user('msg_turn1'), answer('done'), user('msg_current'), answer('done')]).status, 'completed'); // Java test:195
  eq(ev([user('msg_turn1'), answer('done'), user('msg_current'), answer('done'), user('msg_turn3'), answer('done')]).status, 'unknown'); // Java test:200
  // dispatch-level: timeline without our id must NOT confirm delivery
  const h = (method, url, token, body) => {
    if (method === 'POST') return { data: { sessionId: 'S1' } };
    if (url.includes('/runtime/state')) return stateOf('S1');
    if (url.includes('/timeline')) return tlOf('S1', [user('msg_someone_else'), answer('done', 'stale')]);
    throw new Error('unexpected');
  };
  const { client } = mkClient(h);
  const out = await client.dispatch({ task: 'check build', config: BINDING });
  eq(out.delivery, 'unknown_delivery'); eq(out.answer, '');
}

// ---- 5. evaluateSessionStatus taxonomy (Java test:38-46,70-75,201-213) ----
{
  const st = (runtime) => ({ state: { sessionId: 's', runtimeId: 'r', status: runtime } });
  const state = (runtime, more, items, latest = false) => evaluateSessionStatus('s', 'msg_current', st(runtime), tlOf('s', items, more), latest).status;
  eq(state('idle', false, [user('msg_current'), answer('done')]), 'completed');
  eq(state('idle', false, [user('msg_current')]), 'idle_no_reply');
  eq(state('waiting_approval', false, [user('msg_current')]), 'waiting_approval');
  eq(state('running', false, [user('msg_current'), answer('done')]), 'running');
  eq(state('blocked', false, [user('msg_current')]), 'failed');
  eq(state('idle', true, [user('msg_current'), answer('done')]), 'unknown'); // hasMore blocks non-latest window
  eq(state('idle', true, [user('msg_current'), answer('done')], true), 'completed'); // latest window (Java test:210)
  eq(state('idle', true, [user('msg_other'), answer('done')], true), 'unknown'); // Java test:212
  eq(evaluateSessionStatus('s', 'msg_current', { state: { sessionId: 'wrong', status: 'idle' } }, tlOf('s', [user('msg_current'), answer('done')])).status, 'unknown'); // Java test:46
  eq(evaluateSessionStatus('s', 'msg_current', st('idle'), tlOf('wrong', [user('msg_current'), answer('done')])).status, 'unknown'); // Java test:75
  for (const ending of ['failed', 'interrupted']) {
    const partial = { ...answer('done'), turnId: 'turn_1' };
    eq(state('idle', false, [user('msg_current'), partial, { type: 'turn.end', turnId: 'turn_1', status: ending }]), 'failed'); // Java test:72
    eq(state('idle', false, [user('msg_current'), partial, { type: 'turn.end', turnId: 'other_turn', status: ending }]), 'completed'); // Java test:73
  }
  eq(state('idle', false, [user('msg_turn1'), { type: 'turn.end', turnId: 'turn_1', status: 'failed' }, user('msg_current'), answer('done')], true), 'completed'); // Java test:204
}

// ---- 6. 409 taxonomy (Java contractV3, DshClientTest.java:321-331) ----
for (const reason of ['session is running', 'connector is offline', 'takeover disabled', 'other conflict']) {
  let posts = 0, takes = 0;
  const { client, t } = mkClient((method, url) => {
    if (url.endsWith('/takeover')) { takes++; return {}; }
    if (method === 'POST') { posts++; throw conflict(reason); }
    throw new Error('unexpected ' + url);
  });
  const e = await throwsCode(() => client.dispatch({ task: 'check conflict', anchor: 's', config: BINDING }), 'SESSION_CONFLICT');
  eq(e.httpStatus, 409); eq(e.serverCode, reason); eq(e.sessionId, 's');
  const wantTake = reason.includes('takeover');
  eq(takes, wantTake ? 1 : 0, 'takeover only when server asks: ' + reason);
  eq(posts, wantTake ? 2 : 1, 'resubmit only after takeover: ' + reason);
  ok(e.message.includes(reason.includes('running') ? '执行中' : reason.includes('offline') ? '离线' : reason.includes('takeover') ? '接管' : '409'), 'classified message');
  const pend = client.describePending();
  eq(pend[0].sessionId, 's'); eq(pend[0].unknownDelivery, false); // failed 409 clears pending, keeps session (Java 332-337)
}
// takeover success: same clientMessageId resubmitted (Java test:329-331)
{
  const ids = []; const urls = [];
  const h = (method, url, token, body) => {
    urls.push(url);
    if (url.endsWith('/takeover')) { eq(body, {}); return {}; }
    if (method === 'POST') { ids.push(body.clientMessageId); if (ids.length === 1) throw conflict('session is read-only until takeover is enabled'); return { data: { sessionId: 's' } }; }
    if (url.includes('/runtime/state')) return stateOf('s');
    if (url.includes('/timeline')) return tlOf('s', [user(ids[ids.length - 1]), answer('done')]);
    throw new Error('unexpected');
  };
  const { client } = mkClient(h);
  const out = await client.dispatch({ task: 'hello takeover', anchor: 's', config: BINDING });
  eq(out.status, 'submitted'); eq(out.mode, 'continued');
  eq(urls.slice(0, 3), ['https://example.com/api/v2/sessions/s/runtime/messages', 'https://example.com/api/v2/sessions/s/takeover', 'https://example.com/api/v2/sessions/s/runtime/messages']);
  eq(ids[0], ids[1]);
  eq(out.delivery, 'confirmed');
}
// create path 409: NEVER takeover (Java 303 requires anchor); uncertain -> pending lock blocks redispatch
{
  let takes = 0;
  const { client, t } = mkClient((method, url) => {
    if (url.endsWith('/takeover')) { takes++; return {}; }
    if (method === 'POST') throw conflict('takeover required');
    throw new Error('unexpected');
  });
  await throwsCode(() => client.dispatch({ task: 'check build', config: BINDING }), 'UNKNOWN_DELIVERY');
  eq(takes, 0);
  const before = t.calls.length;
  await throwsCode(() => client.dispatch({ task: 'check build again', config: BINDING }), 'UNKNOWN_DELIVERY');
  eq(t.calls.length, before, 'pending lock blocks redispatch before any network call (Java test:232-240)');
  client.releasePending();
  eq(client.describePending().length, 0);
}

// ---- 7. definitive rejections vs uncertain failures (Java test:49-55,154-188) ----
{
  // 401 on continuation -> failed, pending cleared, NO create-and-start fallback
  const { client, t } = mkClient(() => { throw Object.assign(new Error('unauthorized'), { code: 'HTTP_ERROR', httpStatus: 401 }); });
  const e = await throwsCode(() => client.dispatch({ task: 'check build five', anchor: 'S', config: BINDING }), 'DSH_REJECTED');
  eq(e.httpStatus, 401);
  eq(t.calls.length, 1); ok(t.calls[0].url.endsWith('/sessions/S/runtime/messages'));
  const pend = client.describePending();
  eq(pend[0].sessionId, 'S'); eq(pend[0].unknownDelivery, false); eq(pend[0].clientMessageId, '');
}
for (const code of ['session_archived', 'session_unavailable', 'session_deleted', 'session_missing']) {
  const { client, t } = mkClient(() => { throw conflict(code); });
  const e = await throwsCode(() => client.dispatch({ task: 'check build', anchor: 'S', config: BINDING }), 'SESSION_CONFLICT');
  eq(e.serverCode, code); eq(t.calls.length, 1); // no takeover, no replacement session
  const pend = client.describePending();
  eq(pend[0].sessionId, 'S'); eq(pend[0].unknownDelivery, false);
}
{
  const { client, t } = mkClient(() => { throw Object.assign(new Error('gone'), { code: 'HTTP_ERROR', httpStatus: 404 }); });
  await throwsCode(() => client.dispatch({ task: 'check build', anchor: 'S', config: BINDING }), 'DSH_REJECTED');
  eq(t.calls.length, 1); eq(client.describePending()[0].sessionId, 'S');
}
{
  // network failure -> unknown_delivery, anchor preserved, lock held (Java test:163-175)
  const { client, t } = mkClient(() => { throw new Error('network down'); });
  const e = await throwsCode(() => client.dispatch({ task: 'check build four', anchor: 'S', config: BINDING }), 'UNKNOWN_DELIVERY');
  ok(MSG_UUID.test(e.clientMessageId));
  eq(t.calls.length, 1);
  const pend = client.describePending();
  eq(pend[0].sessionId, 'S'); eq(pend[0].unknownDelivery, true);
  await throwsCode(() => client.dispatch({ task: 'again', anchor: 'S', config: BINDING }), 'UNKNOWN_DELIVERY');
  eq(t.calls.length, 1, 'no second POST while unconfirmed');
  client.releasePending({ sessionId: 'S' });
  eq(client.describePending().length, 0);
}

// ---- 8. target/alias routing guard (DshAliasRegistry.resolveForAction:280-298) ----
{
  const targets = [
    { alias: 'Office', connectorId: 'c-office', projectId: 'p', runtimeId: 'r-office', model: MODEL, permission: PERM },
    { alias: 'Lab', connectorId: 'c-lab', projectId: 'p', runtimeId: 'r-lab', model: MODEL, permission: PERM },
  ];
  const h = javaHandler({ sid: 'SX' });
  const { client, t } = mkClient(h, { targets });
  await throwsCode(() => client.dispatch({ task: 'check build' }), 'TARGET_REQUIRED');
  eq(t.calls.length, 0, 'TARGET_REQUIRED before any network request');
  await throwsCode(() => client.dispatch({ task: 'check build', target: 'garage' }), 'ALIAS_NOT_FOUND');
  await throwsCode(() => client.dispatch({ task: 'check build', alias: 'office\u0000' }), 'ALIAS_NOT_FOUND');
  eq(t.calls.length, 0);
  const out = await client.dispatch({ task: 'check build', target: 'OFFICE' }); // normalized exact match
  const post = t.calls.find((c) => c.method === 'POST');
  eq(post.body.connectorId, 'c-office'); eq(post.body.runtimeId, 'r-office');
  eq(out.sessionId, 'SX');
  const out2 = await client.dispatch({ task: 'check build', alias: 'lab' });
  const post2 = t.calls.filter((c) => c.method === 'POST')[1];
  eq(post2.body.connectorId, 'c-lab');
  ok(out2.clientMessageId !== out.clientMessageId);
}
{
  // single target may default; it must still carry a complete ready binding
  const h = javaHandler();
  const { client, t } = mkClient(h, { targets: [{ alias: 'Only', ...BINDING }] });
  await client.dispatch({ task: 'check build' });
  eq(t.calls.find((c) => c.method === 'POST').body.connectorId, 'c');
}

// ---- 9. local guards: msgId format, readiness, invalid anchor — all pre-network ----
{
  const { client, t } = mkClient(javaHandler());
  await throwsCode(() => client.dispatch({ task: 'check build', msgId: 'gw-12345', config: BINDING }), 'INVALID_CLIENT_MESSAGE_ID');
  await throwsCode(() => client.dispatch({ task: 'check build', anchor: '../evil', config: BINDING }), 'INVALID_SESSION_ID');
  await throwsCode(() => client.dispatch({ task: 'check build', config: { connectorId: 'c' } }), 'DSH_NOT_READY'); // partial binding
  await throwsCode(() => client.dispatch({ task: 'check build', config: { ...BINDING, model: 'dsh:model:@@' } }), 'DSH_NOT_READY');
  await throwsCode(() => client.dispatch({ task: 'a', config: BINDING }), 'INVALID_TASK');
  await throwsCode(() => client.dispatch({ task: 'sk-leak check', config: BINDING }), 'INVALID_TASK');
  eq(t.calls.length, 0, 'every local guard rejects before any network call');
  const out = await client.dispatch({ task: 'check build', msgId: 'msg_custom1', config: BINDING });
  eq(out.clientMessageId, 'msg_custom1');
  eq(t.calls[0].body.clientMessageId, 'msg_custom1');
}

// ---- 10. status: taskId->session mapping + sessionId compatibility ----
{
  const h = javaHandler();
  const { client } = mkClient(h);
  const out = await client.dispatch({ task: 'check build one', config: BINDING });
  const byTask = await client.status({ taskId: out.taskId });
  eq(byTask.status, 'completed'); eq(byTask.sessionId, 'S1'); eq(byTask.answer, 'answer-' + h.msgIds[0]); eq(byTask.taskId, out.taskId);
  const bySession = await client.status({ sessionId: 'S1' });
  eq(bySession.status, 'completed'); eq(bySession.answer, 'answer-' + h.msgIds[0]);
  await throwsCode(() => client.status({ taskId: 'msg_nope' }), 'TASK_NOT_FOUND');
  await throwsCode(() => client.status({}), 'INVALID_STATUS_ARGUMENTS');
  // wrong runtime binding in state -> unknown (Java test:66-68)
  const h2 = (method, url, token, body) => {
    if (method === 'POST') return { data: { sessionId: 'S1' } };
    if (url.includes('/runtime/state')) return { state: { sessionId: 'S1', runtimeId: 'WRONG', status: 'idle' } };
    if (url.includes('/timeline')) return tlOf('S1', [user(h2.last), answer('done')]);
    throw new Error('unexpected');
  };
  const wrap = (method, url, token, body) => { if (method === 'POST') h2.last = body.clientMessageId; return h2(method, url, token, body); };
  const c2 = mkClient(wrap);
  const o2 = await c2.client.dispatch({ task: 'check build', config: BINDING });
  eq(o2.delivery, 'unknown_delivery'); eq(o2.answer, '');
  const s2 = await c2.client.status({ taskId: o2.taskId });
  eq(s2.status, 'unknown');
}

// ---- 11. concurrent dispatch lock (Java test:58-63,277-303 shape) ----
{
  let release; const gate = new Promise((r) => { release = r; });
  let lastMsg = null;
  const { client, t } = mkClient(async (method, url, token, body) => {
    if (method === 'POST' && url.endsWith('/create-and-start')) { lastMsg = body.clientMessageId; await gate; return { sessionId: 'S1' }; }
    if (url.includes('/runtime/state')) return stateOf('S1');
    if (url.includes('/timeline')) return tlOf('S1', [user(lastMsg), answer('done')]);
    throw new Error('unexpected ' + url);
  });
  const p1 = client.dispatch({ task: 'check build', config: BINDING });
  eq(t.calls.length, 1);
  await throwsCode(() => client.dispatch({ task: 'duplicate', config: BINDING }), 'UNKNOWN_DELIVERY');
  eq(t.calls.length, 1, 'no duplicate POST while a submission is pending');
  release();
  const out = await p1;
  eq(out.status, 'submitted'); eq(out.delivery, 'confirmed');
}

// ---- 12. strict readiness + attribution: no legacy bridge (Java Config.ready 65-68, 497-546) ----
{
  const { client, t } = mkClient(javaHandler(), { targets: [{ id: 't1', name: 'Mock DSH' }] });
  await throwsCode(() => client.dispatch({ task: 'hello world' }), 'DSH_NOT_READY'); // binding-less target
  eq(t.calls.length, 0);
}
{
  // unattributed timeline shape must NOT confirm delivery, even on a freshly created session
  const h = (method, url) => {
    if (method === 'POST') return { sessionId: 'sess-1' };
    if (url.includes('/runtime/state')) return { state: 'idle' };
    if (url.includes('/timeline')) return { items: [{ role: 'user', text: 'hello world' }, { role: 'assistant', text: 'echo: hello world' }] };
    throw new Error('unexpected');
  };
  const { client } = mkClient(h);
  const out = await client.dispatch({ task: 'hello world', config: BINDING });
  eq(out.delivery, 'unknown_delivery'); eq(out.answer, '');
}
{
  // enabled:false and foreign baseUrl are rejected pre-network
  const { client, t } = mkClient(javaHandler(), { targets: [{ alias: 'Off', ...BINDING, enabled: false }] });
  await throwsCode(() => client.dispatch({ task: 'check build', target: 'Off' }), 'DSH_NOT_READY');
  const c2 = mkClient(javaHandler(), { targets: [{ alias: 'Foreign', ...BINDING, baseUrl: 'https://other.example.com' }] });
  await throwsCode(() => c2.client.dispatch({ task: 'check build', target: 'Foreign' }), 'FOREIGN_TARGET');
  eq(t.calls.length, 0); eq(c2.t.calls.length, 0);
}

// ---- 13. gateway transport error shapes (httpStatus/serverCode/detail) + status ownership drift ----
for (const shape of [
  { code: 'SESSION_CONFLICT', httpStatus: 409, serverCode: 'session is running' },
  { code: 'SESSION_CONFLICT', status: 409, body: { detail: { code: 'session is running' } } },
  { httpStatus: 409, detail: 'session is running' },
]) {
  const { client, t } = mkClient(() => { throw Object.assign(new Error('conflict'), shape); });
  const e = await throwsCode(() => client.dispatch({ task: 'check build', anchor: 's', config: BINDING }), 'SESSION_CONFLICT');
  eq(e.serverCode, 'session is running'); eq(t.calls.length, 1); // running never triggers takeover
}
{
  // ownership drift during a status query -> unknown (Java test:76-81)
  let drift = false;
  const h = javaHandler();
  const { client } = mkClient((method, url, token, body) => {
    if (drift && url.includes('/timeline')) { client.releasePending(); return h(method, url, token, body); }
    return h(method, url, token, body);
  });
  const out = await client.dispatch({ task: 'check build', config: BINDING });
  drift = true;
  const s = await client.status({ taskId: out.taskId });
  eq(s.status, 'unknown');
}

// The response shape cannot prove attribution. A missing GET leaves a submitted task queryable.
for (const createResp of [{ data: { session: { id: 'S1' } } }, { session: { sessionId: 'S1' } }, { data: { id: 'S1' } }]) {
  const h = javaHandler({ createResp });
  let first = true;
  const { client, t } = mkClient((method, ...args) => {
    if (method === 'GET' && first) { first = false; throw new Error('state not available yet'); }
    return h(method, ...args);
  });
  const out = await client.dispatch({ task: 'check build', config: BINDING });
  eq(out.status, 'submitted'); eq(out.sessionId, 'S1'); eq(out.delivery, 'pending');
  eq((await client.status({ taskId: out.taskId })).status, 'completed');
  eq(t.calls.filter(c => c.method === 'POST').length, 1);
}

// A valid previous reply alone cannot complete a continuation, even after POST success.
{
  const h = javaHandler({ perTurn: (id, i) => i ? [user(id)] : [user(id), answer('done', 'old')] });
  const { client, t } = mkClient(h);
  const one = await client.dispatch({ task: 'check build', config: BINDING });
  const two = await client.dispatch({ task: 'check again', config: BINDING });
  eq(one.answer, 'old'); eq(two.answer, ''); eq(two.evaluationStatus, 'idle_no_reply');
  ok(two.delivery !== 'confirmed');
  eq((await client.status({ taskId: one.taskId })).status, 'unknown');
  eq(client.releasePending({ taskId: one.taskId }).released, 0);
  const before = t.calls.length;
  await throwsCode(() => client.dispatch({ task: 'check again', config: BINDING, msgId: one.taskId }), 'DUPLICATE_MESSAGE_ID');
  await throwsCode(() => client.dispatch({ task: 'check again', config: { ...BINDING, runtimeId: 'r2' }, anchor: 'S1' }), 'FOREIGN_TARGET');
  eq(t.calls.length, before);
}

// A stale 409 must neither initiate takeover nor resubmit after the reservation is released.
for (const stage of ['messages', 'takeover']) {
  const { client, t } = mkClient((method, url, token, body) => {
    if (url.endsWith('/' + stage)) client.releasePending({ sessionId: 'S' });
    if (url.endsWith('/runtime/messages')) throw conflict('takeover disabled');
    return {};
  });
  await throwsCode(() => client.dispatch({ task: 'check build', anchor: 'S', config: BINDING }), 'UNKNOWN_DELIVERY');
  eq(t.calls.length, stage === 'messages' ? 1 : 2);
  eq(client.describePending(), []);
}

// No session anchor can be inferred after an ambiguous create. Do not replay it.
for (const httpStatus of [408, 429, 500, null]) {
  const { client, t } = mkClient(() => {
    if (httpStatus) throw Object.assign(new Error('HTTP error'), { httpStatus });
    return { data: {} };
  });
  const e = await throwsCode(() => client.dispatch({ task: 'check build', config: BINDING }), 'UNKNOWN_DELIVERY');
  eq((await client.status({ taskId: e.taskId })).status, 'unknown_delivery');
  await throwsCode(() => client.dispatch({ task: 'check again', config: BINDING }), 'UNKNOWN_DELIVERY');
  eq(t.calls.length, 1);
}

// Verify target precedence and default selections from config, and actual trim-then-length boundaries.
{
  const { client, t } = mkClient(javaHandler(), { targets: [{ alias: 'Office', id: 'desk', connectorId: 'c' }] });
  const config = { ...BINDING, connectorId: 'different' };
  await throwsCode(() => client.dispatch({ task: 'check build', alias: 'missing', config }), 'ALIAS_NOT_FOUND');
  await throwsCode(() => client.dispatch({ task: '  a  ', config }), 'INVALID_TASK');
  await throwsCode(() => client.dispatch({ task: 'leak ' + TOKEN, config }), 'INVALID_TASK');
  await throwsCode(() => client.dispatch({ task: 'check build', config: { ...config, enabled: false } }), 'DSH_NOT_READY');
  eq(t.calls.length, 0);
  const out = await client.dispatch({ target: 'desk', alias: 'Ｏffice', task: '  ' + 'x'.repeat(500) + '  ', config });
  eq(out.delivery, 'confirmed'); eq(t.calls[0].body.connectorId, 'c'); eq(t.calls[0].body.content.length, 500);
  eq(t.calls[0].body.selections, { model: MODEL, permission: PERM });
}

console.log('PASS ' + checks + ' dsh-contract checks (fixtures: android-addon/tests/DshClientTest.java)');
