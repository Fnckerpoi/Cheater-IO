// Cheater-IO WSS Pairing Gateway — protocol constants & helpers (v1 skeleton).
// Spec: docs/park-migration/GATEWAY_PROTOCOL.md. Dependency-free (Node built-ins).
export const MAX_FRAME_BYTES = 128 * 1024;
export const PROTOCOL_VERSION = 1;
export const NAMESPACES = ['dsh', 'llm', 'cortrix', 'codex_kb', 'local_tts', 'proactive_history'];
export const ERR = {
  PARSE_ERROR: -32700, INVALID_REQUEST: -32600, METHOD_NOT_FOUND: -32601,
  INVALID_PARAMS: -32602, INTERNAL_ERROR: -32603, FRAME_TOO_LARGE: -32001,
  UNAUTHORIZED: -32002, PAIRING_INVALID: -32003, NOT_IMPLEMENTED: -32004,
};
export const RPC = '2.0';
export function rpcResult(id, result) { return { jsonrpc: RPC, id, result }; }
export function rpcError(id, code, message, data) {
  const e = { jsonrpc: RPC, id, error: { code, message } };
  if (data !== undefined) e.error.data = data;
  return e;
}
export function rpcNotification(method, params) { return { jsonrpc: RPC, method, params }; }
const HEX = '0123456789abcdef';
function isHex64(s) { return typeof s === 'string' && s.length === 64 && [...s].every(c => HEX.includes(c)); }
export function validatePairingPayload(p) {
  const errors = [];
  if (!p || typeof p !== 'object') return { ok: false, errors: ['payload must be an object'] };
  if (p.v !== PROTOCOL_VERSION) errors.push('v must be 1');
  if (typeof p.url !== 'string' || !(p.url.startsWith('wss://') || p.url.startsWith('ws://'))) errors.push('url must be ws(s)://');
  if (!isHex64(p.certificateSha256)) errors.push('certificateSha256 must be 64-char lowercase hex');
  if (typeof p.pairToken !== 'string' || p.pairToken.length === 0) errors.push('pairToken required');
  if (!['lan', 'loopback', 'wan'].includes(p.scope)) errors.push('scope must be lan|loopback|wan');
  return { ok: errors.length === 0, errors };
}