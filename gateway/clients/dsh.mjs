// Agents-Anywhere /api/v2. Wire reference: android-addon/src/com/turboio/addon/dsh/DshClient.java.
// The injected transport sends parsed JSON and preserves HTTP errors with status and server reason.
import crypto from 'node:crypto';

export const MAX_TASK_LENGTH = 500;
export const MAX_ANSWER_LENGTH = 2000;
const MAX_ID_LENGTH = 200;
const MAX_MODEL_LENGTH = 160;
const MAX_PERMISSION_LENGTH = 64;

const isMap = (v) => v !== null && typeof v === 'object' && !Array.isArray(v);
const optMap = (m, k) => (isMap(m) && isMap(m[k]) ? m[k] : null);
const optString = (m, k) => (isMap(m) && typeof m[k] === 'string' ? m[k] : '');
const unwrapDataObject = (root) => optMap(root, 'data') || (isMap(root) ? root : null);
const firstNonEmpty = (...vals) => { for (const v of vals) { if (typeof v === 'string' && v.trim()) return v.trim(); } return ''; };
const containsControl = (s) => /[\u0000-\u001f\u007f]/.test(s);
const err = (code, message, extra = {}) => Object.assign(new Error(message), { code }, extra);

function cleanToken(value, maxLength) {
  if (typeof value !== 'string') return '';
  const t = value.trim();
  if (!t || t.length > maxLength || containsControl(t) || /\s/.test(t)) return '';
  return t;
}

// Java DshClient.normalizeBaseUrl (167-184): https only, no userinfo/query/fragment, empty or '/' path.
export function normalizeBaseUrl(raw) {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (containsControl(trimmed) || !/^https:\/\/[^/?#@\\\s]+\/?$/i.test(trimmed)) return null;
  let u; try { u = new URL(trimmed); } catch { return null; }
  if (u.protocol !== 'https:') return null;
  if (!u.hostname || u.username || u.password || u.search || u.hash) return null;
  const path = u.pathname;
  if (path && path !== '/') return null;
  return 'https://' + u.hostname.toLowerCase() + (u.port ? ':' + u.port : '');
}

// Java DshClient.validSelection (199-217): dsh:model:<b64url JSON [provider,model,string|null]> /
// dsh:permission:<b64url of read-only|workspace-write|danger-full-access|auto>, canonical unpadded b64url.
export function validSelection(value, model) {
  const prefix = model ? 'dsh:model:' : 'dsh:permission:';
  if (typeof value !== 'string' || !value.startsWith(prefix)) return false;
  if (value.length > (model ? MAX_MODEL_LENGTH : MAX_PERMISSION_LENGTH)) return false;
  const encoded = value.slice(prefix.length);
  if (!/^[A-Za-z0-9_-]+$/.test(encoded)) return false;
  let bytes; try { bytes = Buffer.from(encoded, 'base64url'); } catch { return false; }
  if (bytes.toString('base64url') !== encoded) return false;
  const decoded = bytes.toString('utf8');
  if (Buffer.from(decoded, 'utf8').compare(bytes) !== 0) return false;
  if (!model) return ['read-only', 'workspace-write', 'danger-full-access', 'auto'].includes(decoded);
  let row; try { row = JSON.parse(decoded); } catch { return false; }
  return Array.isArray(row) && row.length === 3
    && typeof row[0] === 'string' && row[0] !== ''
    && typeof row[1] === 'string' && row[1] !== ''
    && (row[2] === null || typeof row[2] === 'string');
}

export function validBinding(baseUrl, connectorId, projectId, runtimeId, model, permission) {
  return normalizeBaseUrl(baseUrl) !== null
    && cleanToken(connectorId, MAX_ID_LENGTH) !== ''
    && cleanToken(projectId, MAX_ID_LENGTH) !== ''
    && cleanToken(runtimeId, MAX_ID_LENGTH) !== ''
    && validSelection(model, true) && validSelection(permission, false);
}

// The client scope already fixes base URL and account. Store only a hash of the token.
export function targetFingerprint({ baseUrl, connectorId, projectId, runtimeId, token }) {
  const base = normalizeBaseUrl(baseUrl);
  if (!base) return '';
  const hash = crypto.createHash('sha256').update(String(token == null ? '' : token), 'utf8').digest('base64url');
  return [base, cleanToken(connectorId, MAX_ID_LENGTH), cleanToken(projectId, MAX_ID_LENGTH), cleanToken(runtimeId, MAX_ID_LENGTH), hash].join('|');
}

// Java DshClient.validateTask (230-248): trim FIRST, then length 2..500, control chars, secret patterns,
// secret leak. Returns an error reason string or null (kept JS signature; dispatch uses the trimmed task).
export function validateTask(task, secrets = []) {
  if (typeof task !== 'string') return 'invalid_task_type';
  const t = task.trim();
  if (t.length < 2 || t.length > MAX_TASK_LENGTH || containsControl(t)) return 'invalid_task_length';
  const lower = t.toLowerCase();
  if (t.includes('sk-') || lower.includes('bearer ')) return 'secret_pattern';
  for (const s of secrets) { if (typeof s === 'string' && s.trim() && t.includes(s.trim())) return 'secret_leak'; }
  return null;
}

// Java DshClient.validateSessionId (250-255).
export function validateSessionId(raw) {
  const cleaned = cleanToken(raw, MAX_ID_LENGTH);
  if (!cleaned || cleaned === '.' || cleaned.includes('..') || /[\\/?#%]/.test(cleaned))
    throw err('INVALID_SESSION_ID', 'invalid_session_id');
  return cleaned;
}

function messageIdOf(value) {
  const id = cleanToken(value, MAX_ID_LENGTH);
  if (!id.startsWith('msg_') || id.length === 4) throw err('INVALID_CLIENT_MESSAGE_ID', 'invalid_client_message_id');
  return id;
}

export function buildDispatchBody({ task, config, msgId }) {
  const { connectorId, projectId, runtimeId, model, permission } = config;
  return {
    connectorId, projectId, runtime: 'dsh', runtimeId, content: task,
    selections: { model, permission }, clientMessageId: messageIdOf(msgId),
  };
}

export function truncateAnswer(s) {
  const t = String(s == null ? '' : s);
  return t.length > MAX_ANSWER_LENGTH ? t.slice(0, MAX_ANSWER_LENGTH) : t;
}

function extractArray(root, keys) {
  if (!isMap(root)) return null;
  for (const k of keys) { if (Array.isArray(root[k])) return root[k]; }
  const data = optMap(root, 'data');
  if (data) for (const k of keys) { if (Array.isArray(data[k])) return data[k]; }
  return null;
}
const TIMELINE_KEYS = ['items', 'timeline', 'events', 'messages', 'data'];

// Java DshClient.extractSessionId (457-473): data.sessionId/data.id, root sessionId/id, session object.
export function extractSessionId(response) {
  if (!isMap(response)) return '';
  const data = unwrapDataObject(response);
  const direct = firstNonEmpty(optString(data, 'sessionId'), optString(data, 'id'), optString(response, 'sessionId'), optString(response, 'id'));
  if (direct) return direct;
  const session = optMap(data, 'session') || optMap(response, 'session');
  if (session) return firstNonEmpty(optString(session, 'id'), optString(session, 'sessionId'));
  return '';
}

// Java DshClient.extractRuntimeState (648-665).
export function extractRuntimeState(payload) {
  if (!isMap(payload)) return '';
  const data = unwrapDataObject(payload);
  const state = optMap(data, 'state');
  if (state) return optString(state, 'status').trim().toLowerCase();
  const runtime = optMap(data, 'runtime') || optMap(payload, 'runtime');
  const raw = firstNonEmpty(
    optString(data, 'state'), optString(data, 'status'), optString(data, 'runtimeState'),
    runtime ? optString(runtime, 'state') : '', runtime ? optString(runtime, 'status') : '',
    optString(payload, 'state'), optString(payload, 'status'));
  return raw.trim().toLowerCase();
}

// Java DshClient.extractMessageText (698-723): string content, part lists, object content, text/answer.
function extractMessageText(message) {
  if (!isMap(message)) return '';
  const content = message.content;
  if (typeof content === 'string') return content.trim();
  if (Array.isArray(content)) {
    let sb = '';
    for (const part of content) {
      if (typeof part === 'string') sb += part;
      else if (isMap(part)) sb += firstNonEmpty(optString(part, 'text'), optString(part, 'content'));
    }
    if (sb.length > 0) return sb.trim();
  }
  const contentObj = optMap(message, 'content');
  if (contentObj) { const t = firstNonEmpty(optString(contentObj, 'text'), optString(contentObj, 'content')); if (t) return t; }
  return firstNonEmpty(optString(message, 'text'), optString(message, 'answer'));
}

// Java extractLatestAssistantMessage (676-696): strict role=assistant && type=message, last one wins.
function latestAssistantMessage(items) {
  let latest = null;
  for (const raw of items) {
    const item = isMap(raw) ? raw : null; if (!item) continue;
    const node = optMap(item, 'item') || item;
    const role = firstNonEmpty(optString(node, 'role'), optString(item, 'role')).toLowerCase();
    const type = firstNonEmpty(optString(node, 'type'), optString(item, 'type')).toLowerCase();
    if (role === 'assistant' && type === 'message') {
      const status = firstNonEmpty(optString(node, 'status'), optString(item, 'status')).toLowerCase();
      let text = extractMessageText(node);
      if (!text && node !== item) text = extractMessageText(item);
      latest = { status, text };
    }
  }
  return latest;
}

// Lenient public helper (kept export): latest non-empty assistant text, any item shape.
export function extractLatestAssistant(timeline) {
  const items = extractArray(unwrapDataObject(timeline) || {}, TIMELINE_KEYS) || [];
  let text = '';
  for (const raw of items) {
    if (!isMap(raw)) continue;
    const item = raw;
    const node = item.item ?? item.message ?? item;
    const role = firstNonEmpty(optString(node, 'role'), optString(item, 'role')).toLowerCase();
    if (role === 'assistant') {
      const t = extractMessageText(node) || (node !== item ? extractMessageText(item) : '');
      if (t) text = t;
    }
  }
  return text;
}

// Java matchesClientMessageId (640-646).
function matchesClientMessageId(node, item, clientMessageId) {
  if (!clientMessageId) return false;
  const source = optMap(node, 'source') || optMap(item, 'source');
  if (!source) return false;
  return optString(source, 'clientMessageId') === clientMessageId;
}

// Java DshClient.evaluateSessionStatus (497-637): turn attribution by THIS clientMessageId,
// session binding checks, hasMore semantics, turn.end failure terminals, runtime-state taxonomy.
export function evaluateSessionStatus(sessionId, clientMessageId, runtimeStatePayload, timelinePayload, latestWindow = false) {
  const actualState = optMap(unwrapDataObject(runtimeStatePayload), 'state');
  if (!actualState || optString(actualState, 'sessionId') !== sessionId)
    return { status: 'unknown', message: '运行状态会话绑定不匹配。' };
  const runtimeState = extractRuntimeState(runtimeStatePayload);
  const data = unwrapDataObject(timelinePayload) || {};
  if (optString(data, 'sessionId') !== sessionId)
    return { status: 'unknown', message: '时间线会话绑定不匹配。' };
  const hasMore = data.hasMore === true || (isMap(timelinePayload) && timelinePayload.hasMore === true);
  if (hasMore && !latestWindow) return { status: 'unknown', message: '时间线分页不完整，不能确认完成。' };
  const items = extractArray(data, TIMELINE_KEYS) || [];
  let turnStart = -1;
  for (let i = 0; i < items.length; i++) {
    const item = isMap(items[i]) ? items[i] : null; if (!item) continue;
    const node = optMap(item, 'item') || item;
    if (optString(node, 'role') !== 'user' || optString(node, 'type') !== 'message') continue;
    if (matchesClientMessageId(node, item, clientMessageId)) { turnStart = i; break; }
  }
  if (turnStart < 0)
    return { status: 'unknown', message: hasMore ? '时间线分页不完整，未找到本次 clientMessageId 对应用户消息。' : '未找到本次 clientMessageId 对应用户消息。' };
  const scoped = [];
  for (let i = turnStart + 1; i < items.length; i++) {
    const item = isMap(items[i]) ? items[i] : null; if (!item) continue;
    const node = optMap(item, 'item') || item;
    if (optString(node, 'role') === 'user' && optString(node, 'type') === 'message')
      return { status: 'unknown', message: '出现后续用户消息，不能归因到本次任务。' };
    scoped.push(item);
  }
  const turns = new Set();
  for (const item of scoped) {
    const node = optMap(item, 'item') || item;
    if (optString(node, 'role') === 'assistant' && optString(node, 'type') === 'message' && optString(node, 'turnId')) turns.add(optString(node, 'turnId'));
  }
  for (const item of scoped) {
    const node = optMap(item, 'item') || item;
    if (optString(node, 'type') === 'turn.end' && turns.has(optString(node, 'turnId'))
      && ['failed', 'interrupted', 'cancelled', 'canceled', 'error'].includes(optString(node, 'status')))
      return { status: 'failed', message: '本轮存在明确失败或中断终态，不能按空闲或部分回复报完成。', sessionId };
  }
  const latest = latestAssistantMessage(scoped);
  const base = { sessionId, runtimeState, untrusted_external_data: true };
  if (runtimeState === 'waiting_approval') {
    const out = { status: 'waiting_approval', ...base, message: 'DSH 会话正在等待权限审批，请到电脑端 DSH 或 Agents-Anywhere 处理审批。' };
    if (latest && latest.text) out.answer = truncateAnswer(latest.text);
    return out;
  }
  if (runtimeState === 'error' || runtimeState === 'blocked') {
    const out = { status: 'failed', ...base, message: 'DSH 会话执行失败或受阻（' + runtimeState + '），请检查电脑端 DSH。' };
    if (latest && latest.text) out.answer = truncateAnswer(latest.text);
    return out;
  }
  const runtimeActive = runtimeState === 'running' || runtimeState === 'starting' || runtimeState === 'pending';
  if (latest) {
    if (latest.status === 'done' && runtimeState === 'idle')
      return { status: 'completed', completionEvidence: 'assistant_done_and_idle', ...base, answer: truncateAnswer(latest.text) };
    if (latest.status === 'running' || runtimeActive)
      return { status: 'running', ...base, answer: truncateAnswer(latest.text), message: 'DSH 正在执行中，尚未完成。' };
    if (latest.status === 'error' || latest.status === 'failed')
      return { status: 'failed', ...base, answer: truncateAnswer(latest.text), message: 'DSH 回复状态异常（' + latest.status + '）。' };
  }
  if (runtimeState === 'idle')
    return { status: 'idle_no_reply', ...base, message: '会话已空闲但未产出回复，可能本机模型配额不足或执行中断，请检查电脑端 DSH' };
  if (runtimeActive)
    return { status: 'running', ...base, message: 'DSH 任务正在启动或运行中，尚无助手文本输出。' };
  return { status: 'failed', ...base, runtimeState: runtimeState || 'unknown', message: '无法确认 DSH 会话完成状态，请检查电脑端 DSH。' };
}

// NFKC and whitespace folding, with common full-fold expansions for aliases.
export function normalizeAlias(raw) {
  if (typeof raw !== 'string' || /\p{C}/u.test(raw)) return '';
  return raw.normalize('NFKC').trim().replace(/\s+/gu, ' ').toLowerCase().replaceAll('ß', 'ss').replaceAll('ς', 'σ');
}

function resolveTarget(targets, target, alias) {
  const requested = [target, alias].filter(v => v != null && v !== '');
  if (requested.some(v => typeof v !== 'string' || /\p{C}/u.test(v))) throw err('ALIAS_NOT_FOUND', '无效的目标别名。');
  const keys = requested.map(normalizeAlias).filter(Boolean);
  if (!keys.length) {
    if (targets.length > 1) throw err('TARGET_REQUIRED', '配置了多个目标，请指定 target 或 alias。');
    return targets[0];
  }
  const matches = targets.filter(entry => {
    const names = [entry.aliasKey, entry.alias, entry.id, entry.name].map(normalizeAlias);
    return keys.every(key => names.includes(key));
  });
  if (matches.length !== 1) throw err('ALIAS_NOT_FOUND', '无法唯一匹配目标别名。');
  return matches[0];
}

function resolveBinding(base, entry, config) {
  if (entry?.baseUrl && normalizeBaseUrl(entry.baseUrl) !== base) throw err('FOREIGN_TARGET', '目标服务地址不匹配。');
  const field = key => cleanToken(entry?.[key] ?? config?.[key], MAX_ID_LENGTH);
  const connectorId = field('connectorId'), projectId = field('projectId'), runtimeId = field('runtimeId');
  const model = field('model'), permission = field('permission');
  if (entry?.enabled === false || config?.enabled === false || !validBinding(base, connectorId, projectId, runtimeId, model, permission))
    throw err('DSH_NOT_READY', 'DSH 未启用或目标绑定不完整。');
  return { connectorId, projectId, runtimeId, model, permission };
}

// Java HttpStatusException.sessionUnavailable (35-40).
function sessionUnavailable(status, code) {
  if (status === 404) return true;
  if (status < 400 || status >= 500) return false;
  return ['session_archived', 'session_unavailable', 'session_deleted', 'session_missing'].includes(code);
}

function httpStatusOf(e) { const n = Number(e && (e.httpStatus ?? e.status)); return Number.isFinite(n) ? n : 0; }
function isConflict(e) { return httpStatusOf(e) === 409 || (!httpStatusOf(e) && e?.code === 'SESSION_CONFLICT'); }

function serverReason(e) {
  const body = e?.body ?? e?.json ?? e;
  const detail = body?.detail;
  const code = ['SESSION_CONFLICT', 'HTTP_ERROR'].includes(body?.code) ? '' : body?.code;
  return firstNonEmpty(e?.serverCode, e?.reason, detail?.code, detail?.message, detail,
    code, body?.data?.code, body?.error?.code, e?.serverMessage, e?.message);
}

function conflictMessage(reason) {
  const lower = reason.toLowerCase();
  if (lower.includes('running')) return '目标会话正在执行中，请等待当前回复完成后再发送';
  if (lower.includes('offline')) return '电脑端 Connector 离线';
  if (lower.includes('takeover')) return '会话尚未开启接管';
  return '服务端拒绝提交（409），请稍后重试';
}

export function createDshClient({ baseUrl, token, targets = [], transport, enabled = true }) {
  const base = normalizeBaseUrl(baseUrl);
  const bearer = typeof token === 'string' ? token.trim() : '';
  const root = base + '/api/v2/sessions/';
  // Each target owns one in-memory slot. Both maps point at the same submission object.
  const sessions = new Map();
  const tasks = new Map();

  function checkReady() {
    if (!base) throw err('INVALID_BASEURL', 'baseUrl must be https with empty path');
    if (!enabled || !bearer || containsControl(bearer)) throw err('DSH_NOT_READY', 'DSH 未启用或令牌无效。');
  }

  async function statusFor(record) {
    const { sessionId, clientMessageId, fp, binding = {} } = record;
    const current = () => !fp || sessions.get(fp) === record;
    const unknown = { status: 'unknown', sessionId, message: '运行时绑定不匹配或任务归属变化。' };
    if (!current()) return unknown;
    if (!sessionId) return { status: 'unknown_delivery', message: '提交结果未知，请在 Agents-Anywhere 核对。' };
    const statePayload = await transport.send('GET', root + sessionId + '/runtime/state', bearer, null);
    const state = optMap(unwrapDataObject(statePayload), 'state');
    const expected = { runtime: 'dsh', connectorId: binding.connectorId, projectId: binding.projectId, runtimeId: binding.runtimeId };
    if (!current() || state?.sessionId !== sessionId || Object.entries(expected).some(([key, value]) =>
      value && Object.hasOwn(state, key) && state[key] !== value)) return unknown;
    if (!clientMessageId) {
      if (binding.runtimeId && binding.runtimeId !== state.runtimeId) return unknown;
      return { status: 'session_selected', runtimeState: extractRuntimeState(statePayload), sessionId,
        message: '已选择会话，尚无本机发送的本轮消息', untrusted_external_data: true };
    }
    const timeline = await transport.send('GET', root + sessionId + '/timeline?mode=latest&limit=200', bearer, null);
    if (!current()) return unknown;
    return evaluateSessionStatus(sessionId, clientMessageId, statePayload, timeline, true);
  }

  return {
    listTargets() { return targets; },

    async dispatch({ task, anchor = '', config = {}, msgId, target, alias } = {}) {
      checkReady();
      const entry = resolveTarget(targets, target, alias);
      const binding = resolveBinding(base, entry, config);
      const taskErr = validateTask(task, [bearer]);
      if (taskErr) throw err('INVALID_TASK', taskErr, { reason: taskErr });
      const fp = targetFingerprint({ baseUrl: base, ...binding, token: bearer });
      const stored = sessions.get(fp);
      if (stored?.unknownDelivery)
        throw err('UNKNOWN_DELIVERY', '提交结果尚未确认，禁止重复派发。', { clientMessageId: stored.clientMessageId });
      const sid = anchor == null || anchor === '' ? stored?.sessionId || '' : validateSessionId(anchor);
      if (sid && [...sessions.values()].some(rec => rec.sessionId === sid && rec.fp !== fp))
        throw err('FOREIGN_TARGET', '该会话已绑定其他目标。');
      const taskId = msgId == null || msgId === '' ? 'msg_' + crypto.randomUUID() : messageIdOf(msgId);
      if (tasks.has(taskId)) throw err('DUPLICATE_MESSAGE_ID', '该消息编号已用于其他提交。');
      const body = sid
        ? { content: task.trim(), clientMessageId: taskId }
        : buildDispatchBody({ task: task.trim(), config: binding, msgId: taskId });
      const endpoint = root + (sid ? sid + '/runtime/messages' : 'create-and-start');

      // Reserve synchronously before I/O. A released or replaced slot cannot be updated by a late response.
      const record = { fp, binding, sessionId: sid, clientMessageId: taskId, unknownDelivery: true };
      sessions.set(fp, record);
      tasks.set(taskId, record);
      const checkOwner = () => {
        if (sessions.get(fp) !== record)
          throw err('UNKNOWN_DELIVERY', '请求归属变化，不能报告提交成功。', { clientMessageId: taskId });
      };
      let response;
      try {
        try { response = await transport.send('POST', endpoint, bearer, body); }
        catch (e) {
          if (!sid || !isConflict(e) || !serverReason(e).toLowerCase().includes('takeover')) throw e;
          checkOwner();
          await transport.send('POST', root + sid + '/takeover', bearer, {});
          checkOwner();
          response = await transport.send('POST', endpoint, bearer, body);
        }
        checkOwner();
        if (!sid) record.sessionId = validateSessionId(extractSessionId(response));
        record.unknownDelivery = false;
      } catch (e) {
        checkOwner();
        const status = isConflict(e) ? 409 : httpStatusOf(e);
        const reason = serverReason(e);
        const conflict = sid && status === 409;
        if (conflict || [401, 403, 422].includes(status) || (sid && sessionUnavailable(status, reason))) {
          sessions.set(fp, { ...record, clientMessageId: '', unknownDelivery: false });
          tasks.delete(taskId);
          const message = conflict ? conflictMessage(reason) : '服务端拒绝提交，保留原会话。';
          throw err(conflict ? 'SESSION_CONFLICT' : 'DSH_REJECTED', message,
            { httpStatus: status, serverCode: reason, reason, detail: e?.detail, sessionId: sid });
        }
        throw err('UNKNOWN_DELIVERY', '提交结果未确认，禁止自动重发。',
          { taskId, clientMessageId: taskId, sessionId: sid, httpStatus: status, serverCode: reason });
      }

      // A successful POST establishes submission. A read failure cannot invalidate it or trigger another POST.
      let evaluation;
      try { evaluation = await statusFor(record); }
      catch { evaluation = { status: 'pending' }; }
      const delivery = evaluation.status === 'completed' ? 'confirmed'
        : evaluation.status === 'unknown' ? 'unknown_delivery' : 'pending';
      return {
        status: 'submitted', mode: sid ? 'continued' : 'created', sessionId: record.sessionId, taskId,
        clientMessageId: taskId, answer: evaluation.answer || '', delivery, runtimeState: evaluation.runtimeState || '',
        evaluationStatus: evaluation.status, untrusted_external_data: true,
      };
    },

    async status({ sessionId, taskId } = {}) {
      checkReady();
      if (taskId != null && taskId !== '') {
        const record = tasks.get(taskId);
        if (!record) throw err('TASK_NOT_FOUND', '没有该 taskId 对应的 DSH 任务。');
        if (sessionId && sessionId !== record.sessionId) throw err('INVALID_STATUS_ARGUMENTS', 'taskId 与 sessionId 不匹配。');
        return { ...await statusFor(record), taskId };
      }
      if (sessionId == null || sessionId === '') throw err('INVALID_STATUS_ARGUMENTS', 'status 需要 taskId 或 sessionId。');
      const sid = validateSessionId(sessionId);
      const matches = [...sessions.values()].filter(rec => rec.sessionId === sid);
      if (matches.length > 1) return { status: 'unknown', message: '会话对应多个目标，无法确认归属。' };
      return statusFor(matches[0] ?? { sessionId: sid });
    },

    describePending() {
      return [...sessions.values()].map(({ fp, sessionId, clientMessageId, unknownDelivery }) => ({
        targetFingerprint: fp, sessionId, clientMessageId, unknownDelivery, hasSession: !!sessionId,
      }));
    },

    // Local release only. A stale taskId cannot release a newer reservation on the same target.
    releasePending({ sessionId, taskId } = {}) {
      let released = 0;
      for (const [fp, record] of sessions) {
        if (taskId != null && taskId !== record.clientMessageId) continue;
        if (sessionId != null && sessionId !== record.sessionId) continue;
        sessions.delete(fp);
        released++;
      }
      return { status: 'released', released, message: '已停止本地跟踪，远端会话不受影响。' };
    },
  };
}
