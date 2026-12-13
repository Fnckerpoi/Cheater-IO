// Cheater-IO WSS Pairing Gateway — v1 server (dependency-free).
// Pairing handshake + JSON-RPC 2.0 routing + 128KiB frame guard + capabilities.
// Business namespaces dispatch to Node client adapters (clients/) when backends are configured;
// unconfigured methods return NOT_IMPLEMENTED with a reuse hint (never a fake success).
// Method/reuse registry is derived from protocol-contract.json (single source of truth).
import http from 'node:http';
import https from 'node:https';
import crypto from 'node:crypto';
import { pathToFileURL } from 'node:url';
import { acceptKey, encodeFrame, WSDecoder } from './ws-codec.mjs';
import { MAX_FRAME_BYTES, PROTOCOL_VERSION, NAMESPACES, ERR, rpcResult, rpcError, rpcNotification } from './protocol.mjs';
import { buildClients, realTransports } from './clients/index.mjs';
import contract from './protocol-contract.json' with { type: 'json' };

const CRLF = String.fromCharCode(13, 10);
// R02/N05: derive the degradation registry from the contract so Java/Node/Markdown cannot drift.
const REUSE = { ...contract.reuse };
for (const [alias, canonical] of Object.entries(contract.compatAliases || {})) REUSE[alias] = REUSE[canonical] || canonical;
const PAIR_TTL_MS = 5 * 60 * 1000; // N03: short-lived pairing token
function isLoopback(h) { return h === '127.0.0.1' || h === 'localhost' || h === '::1'; }
// R01: fingerprint the leaf certificate DER bytes, not the PEM file text.
function certFingerprint(certPem) { return crypto.createHash('sha256').update(new crypto.X509Certificate(certPem).raw).digest('hex'); }

export function createGateway(opts = {}) {
  const host = opts.host || '127.0.0.1';
  const tls = opts.tls || null;
  if (!tls && !isLoopback(host)) throw new Error('TLS is required outside loopback');
  const clients = buildClients(opts.backends || {}, opts.transports || realTransports);
  const state = { pairToken: crypto.randomUUID(), pairExpires: Date.now() + PAIR_TTL_MS };
  const certSha = tls ? certFingerprint(tls.cert) : crypto.createHash('sha256').update('cheater-gw-dev-loopback').digest('hex');
  const server = tls ? https.createServer({ key: tls.key, cert: tls.cert }) : http.createServer();
  const conns = new Set();

  const handlers = Object.create(null);
  if (clients.dsh) {
    handlers['dsh.list_targets'] = async () => ({ targets: clients.dsh.listTargets() });
    handlers['dsh.dispatch'] = async (p) => clients.dsh.dispatch(p);
    handlers['dsh.status'] = async (p) => clients.dsh.status(p);
  }
  if (clients.cortrix) {
    handlers['kb.namespaces'] = async () => ({ namespaces: (await clients.cortrix.namespaces()).namespaces });
    handlers['kb.query'] = async ({ query, namespaces, namespace, topK }) => clients.cortrix.query({
      query, namespaces: namespaces ?? (namespace ? [namespace] : undefined), topK,
    });
  }
  if (clients.llm) {
    handlers['llm.chat.stream'] = async (p, ctx) => {
      const taskId = typeof p.taskId === 'string' && p.taskId ? p.taskId : 'llm-' + crypto.randomUUID();
      const cancel = new AbortController();
      const signal = AbortSignal.any([cancel.signal, AbortSignal.timeout(opts.backends.llm.budgetMs ?? 25000)]);
      let total = 0, overflow;
      const r = await clients.llm.chatStream({ messages: p.messages, model: p.model, signal,
        onDelta(delta) {
          const event = rpcNotification('llm.delta', { taskId, delta });
          const frameBytes = Buffer.byteLength(JSON.stringify(event));
          total += Buffer.byteLength(delta);
          if (total > MAX_FRAME_BYTES || frameBytes > MAX_FRAME_BYTES) {
            overflow = Object.assign(new Error('stream exceeds 128KiB'), { code: 'FRAME_TOO_LARGE', frameBytes: Math.max(total, frameBytes) });
            cancel.abort();
            return;
          }
          ctx.notify('llm.delta', event.params);
        },
      }).catch(e => { throw overflow ?? e; });
      if (overflow) throw overflow;
      return { taskId, fullText: r.fullText };
    };
  }
  if (clients.tts) {
    handlers['tts.synthesize'] = async ({ text }) => {
      const r = await clients.tts.synthesize({ text });
      return { taskId: r.taskId, segments: r.segments, pcmBytes: r.pcmBytes, wavBase64: r.wav.toString('base64') };
    };
  }

  async function handle(conn, text, send, notify) {
    let msg;
    try { msg = JSON.parse(text); } catch { send(rpcError(null, ERR.PARSE_ERROR, 'invalid JSON')); return; }
    if (!msg || msg.jsonrpc !== '2.0' || typeof msg.method !== 'string') { send(rpcError(msg && msg.id !== undefined ? msg.id : null, ERR.INVALID_REQUEST, 'expected JSON-RPC 2.0 request')); return; }
    const id = msg.id === undefined ? null : msg.id;
    if (id !== null && typeof id !== 'string' && !Number.isFinite(id)) return send(rpcError(null, ERR.INVALID_REQUEST, 'invalid id'));
    const method = msg.method; const params = msg.params ?? {};
    if (!conn.authed && method !== 'sys.ping' && method !== 'auth.exchange') return send(rpcError(id, ERR.UNAUTHORIZED, 'auth.exchange required first'));
    if (typeof params !== 'object' || Array.isArray(params)) return send(rpcError(id, ERR.INVALID_PARAMS, 'params must be an object'));
    if (method === 'sys.ping') { send(rpcResult(id, { pong: true })); return; }
    if (method === 'auth.exchange') {
      if (conn.authed || Date.now() >= state.pairExpires) return send(rpcError(id, ERR.PAIRING_INVALID, 'pairing invalid or expired'));
      if (typeof params.pairToken !== 'string' || params.pairToken !== state.pairToken) { send(rpcError(id, ERR.PAIRING_INVALID, 'pairToken invalid or already used')); return; }
      conn.authed = true; conn.sessionToken = crypto.randomUUID(); state.pairToken = crypto.randomUUID(); state.pairExpires = Date.now() + PAIR_TTL_MS;
      send(rpcResult(id, { sessionToken: conn.sessionToken, protocolVersion: PROTOCOL_VERSION })); return;
    }

    if (method === 'sys.capabilities') {
      send(rpcResult(id, { protocolVersion: PROTOCOL_VERSION, transport: tls ? 'wss' : 'ws', maxFrameBytes: MAX_FRAME_BYTES, namespaces: NAMESPACES, liveMethods: Object.keys(handlers), reuseMethods: Object.keys(REUSE), skeleton: Object.keys(handlers).length === 0 })); return;
    }
    if (handlers[method]) {
      try {
        const result = await handlers[method](params, { notify });
        send(rpcResult(id, result), method === 'llm.chat.stream' ? result.taskId : undefined);
      } catch (e) {
        const data = { code: e.code, frameBytes: e.frameBytes };
        if (method === 'dsh.dispatch' && e.code === 'UNKNOWN_DELIVERY') {
          data.taskId = e.taskId ?? e.clientMessageId;
          data.clientMessageId = e.clientMessageId ?? e.taskId;
        }
        send(rpcError(id, e.code === 'FRAME_TOO_LARGE' ? ERR.FRAME_TOO_LARGE : ERR.INTERNAL_ERROR, e.message || 'handler error', data));
      }
      return;
    }
    if (Object.hasOwn(REUSE, method)) { send(rpcError(id, ERR.NOT_IMPLEMENTED, 'backend not configured for ' + method, { reuse: REUSE[method] })); return; }
    send(rpcError(id, ERR.METHOD_NOT_FOUND, 'unknown method: ' + method));
  }

  server.on('upgrade', (req, socket, head) => {
    const key = req.headers['sec-websocket-key'];
    if (!key || req.url !== '/cheater-gw') { socket.destroy(); return; }
    socket.write(['HTTP/1.1 101 Switching Protocols', 'Upgrade: websocket', 'Connection: Upgrade', 'Sec-WebSocket-Accept: ' + acceptKey(key), '', ''].join(CRLF));
    socket.setNoDelay(true);
    const dec = new WSDecoder(MAX_FRAME_BYTES);
    const conn = { socket, authed: false, sessionToken: null };
    conns.add(conn);
    // Measure the actual envelope, including the request id, UTF-8 and base64 expansion.
    const send = (obj, completedTask) => {
      if (!socket.writable) return;
      let text = JSON.stringify(obj);
      const frameBytes = Buffer.byteLength(text);
      if (frameBytes > MAX_FRAME_BYTES) {
        text = JSON.stringify(rpcError(obj.id ?? null, ERR.FRAME_TOO_LARGE, 'response exceeds 128KiB', { code: 'FRAME_TOO_LARGE', frameBytes }));
        if (Buffer.byteLength(text) > MAX_FRAME_BYTES) text = JSON.stringify(rpcError(null, ERR.FRAME_TOO_LARGE, 'response exceeds 128KiB'));
      } else if (completedTask) {
        notify('llm.done', { taskId: completedTask });
      }
      socket.write(encodeFrame(0x1, text));
    };
    const notify = (method, params) => send(rpcNotification(method, params));
    const decoder = new TextDecoder('utf-8', { fatal: true });
    const message = Buffer.alloc(MAX_FRAME_BYTES);
    let used = 0, fragmented = false;
    function close(code) {
      const payload = Buffer.alloc(2); payload.writeUInt16BE(code);
      socket.end(encodeFrame(8, payload));
    }
    function oversized() {
      send(rpcError(null, ERR.FRAME_TOO_LARGE, 'message exceeds 128KiB'));
      close(1009);
    }
    function receive(chunk) {
      if (!socket.writable) return;
      let frames;
      try { frames = dec.push(chunk); } catch (e) {
        if (e.code === 'FRAME_TOO_LARGE') return oversized();
        return socket.destroy();
      }
      for (const { opcode, fin, masked, reserved, payload } of frames) {
        if (!masked || reserved) return close(1002);
        if (opcode >= 8) {
          if (!fin || opcode > 10 || payload.length > 125) return close(1002);
          if (opcode === 8) return payload.length === 1 ? close(1002) : socket.end(encodeFrame(8, payload));
          if (opcode === 9) socket.write(encodeFrame(10, payload));
          continue;
        }
        if (opcode !== (fragmented ? 0 : 1)) return close(opcode === 2 ? 1003 : 1002);
        if (payload.length > MAX_FRAME_BYTES - used) return oversized();
        used += payload.copy(message, used);
        fragmented = !fin;
        if (fragmented) continue;
        let text;
        try { text = decoder.decode(message.subarray(0, used)); } catch { return close(1007); }
        used = 0;
        handle(conn, text, send, notify).catch(() => send(rpcError(null, ERR.INTERNAL_ERROR, 'handler error')));
      }
    }
    socket.on('data', receive);
    if (head.length) receive(head);
    socket.on('close', () => conns.delete(conn));
    socket.on('error', () => conns.delete(conn));
  });

  const api = {
    server,
    listen() { return new Promise((res) => { server.listen(opts.port || 0, host, () => res(api)); }); },
    get port() { return server.address().port; },
    pairing() {
      if (Date.now() >= state.pairExpires) {
        state.pairToken = crypto.randomUUID(); state.pairExpires = Date.now() + PAIR_TTL_MS;
      }
      const hostname = host.includes(':') ? '[' + host + ']' : host;
      return { v: PROTOCOL_VERSION, url: (tls ? 'wss' : 'ws') + '://' + hostname + ':' + server.address().port + '/cheater-gw',
        certificateSha256: certSha, pairToken: state.pairToken, scope: isLoopback(host) ? 'loopback' : 'lan' };
    },
    close() { for (const c of conns) { try { c.socket.destroy(); } catch {} } return new Promise((res) => server.close(() => res())); },
  };
  return api;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = Number(process.env.GW_PORT || 7443);
  const gw = createGateway({ port });
  gw.listen().then(() => {
    console.log('Cheater-IO Pairing Gateway listening on ' + gw.pairing().url);
    console.log('Pairing payload (QR):');
    console.log(JSON.stringify(gw.pairing(), null, 2));
    console.log('No backends configured: business methods return NOT_IMPLEMENTED until endpoints/credentials are supplied.');
  });
}
