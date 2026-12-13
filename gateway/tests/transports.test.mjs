// Loopback only. Exercise real Node HTTP streams, WebSocket headers, and cancellation.
import assert from 'node:assert/strict';
import http from 'node:http';
import { once } from 'node:events';
import { realTransports, buildClients } from '../clients/index.mjs';
import { acceptKey, encodeFrame } from '../ws-codec.mjs';
import { mockConfig, mockCortrixTransport } from '../backends/mock.mjs';

const crlf = String.fromCharCode(13, 10);
const mcp = mockCortrixTransport();
const methods = [];
const dshRequests = [];
const hangingClosed = Promise.withResolvers();
const server = http.createServer(async (req, res) => {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  const payload = JSON.parse(Buffer.concat(chunks).toString() || '{}');
  if (req.url === '/stall') { res.on('close', hangingClosed.resolve); return; }
  if (req.url === '/large') return res.end('x'.repeat(1048577));
  if (req.url.startsWith('/api/v2/sessions/demo/')) {
    const route = req.url.slice('/api/v2/sessions/demo/'.length);
    dshRequests.push({ route, payload });
    if (route === 'runtime/messages' && (dshRequests.length === 1 || payload.content === 'busy test')) {
      res.writeHead(409);
      const code = payload.content === 'busy test' ? 'session is running' : 'takeover required';
      return res.end(JSON.stringify({ detail: { code } }));
    }
    if (route === 'runtime/state') return res.end(JSON.stringify({ state: { sessionId: 'demo', runtimeId: 'r' } }));
    return res.end('{}');
  }
  if (req.url === '/conflict') {
    res.writeHead(409);
    return res.end(JSON.stringify({ error: { code: 'session_running' } }));
  }
  if (req.url === '/mcp') {
    methods.push(payload.method);
    const reply = await mcp.post(req.url, { 'Mcp-Session-Id': req.headers['mcp-session-id'] }, payload);
    if (payload.method !== 'tools/call') {
      res.writeHead(reply.code, { ...reply.headers, 'Content-Type': 'application/json' });
      return res.end(JSON.stringify(reply.json));
    }
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    res.write('data: ' + JSON.stringify(reply.json) + crlf + crlf);
    return; // An SSE response must not wait for EOF.
  }
  res.writeHead(req.url === '/error' ? 503 : 200, { 'Content-Type': 'text/event-stream' });
  res.write('data: ' + JSON.stringify({ delta: '中文' }) + crlf[0]);
  setImmediate(() => res.end(crlf[1] + crlf + 'data: [DONE]' + crlf + crlf));
});
let wsAuth, closed;
const wsClosed = Promise.withResolvers();
server.on('upgrade', (req, socket) => {
  wsAuth = req.headers.authorization;
  socket.on('error', () => socket.destroy());
  socket.on('data', () => { socket.end(encodeFrame(8, Buffer.alloc(0))); });
  socket.on('close', () => { closed = true; wsClosed.resolve(); });
  socket.write(['HTTP/1.1 101 Switching Protocols', 'Upgrade: websocket', 'Connection: Upgrade',
    'Sec-WebSocket-Accept: ' + acceptKey(req.headers['sec-websocket-key']), '', ''].join(crlf));
  socket.write(encodeFrame(2, Buffer.from([1, 2])));
});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const url = 'http://127.0.0.1:' + server.address().port;
const watchdog = setTimeout(() => { throw new Error('loopback timeout'); }, 8000);
try {
  await assert.rejects(realTransports.dsh.send('POST', url + '/conflict', '', {}),
    { httpStatus: 409, serverCode: 'session_running', code: 'SESSION_CONFLICT' });
  await assert.rejects(realTransports.dsh.send('GET', url + '/large', ''), { code: 'RESPONSE_TOO_LARGE' });
  // Only change the destination to the local HTTP fixture, preserving the real response adapter.
  const dshTransport = { send(method, endpoint, token, body) {
    return realTransports.dsh.send(method, url + new URL(endpoint).pathname, token, body);
  } };
  const { dsh } = buildClients({ dsh: mockConfig.dsh }, { dsh: dshTransport });
  const continued = await dsh.dispatch({ task: 'check build', anchor: 'demo' });
  assert.equal(continued.mode, 'continued');
  assert.deepEqual(dshRequests.slice(0, 3).map(r => r.route), ['runtime/messages', 'takeover', 'runtime/messages']);
  assert.deepEqual(dshRequests[0].payload, dshRequests[2].payload);
  const before = dshRequests.length;
  await assert.rejects(dsh.dispatch({ task: 'busy test', anchor: 'demo' }),
    { code: 'SESSION_CONFLICT', serverCode: 'session is running' });
  assert.equal(dshRequests.length, before + 1);
  const { cortrix, llm } = buildClients({ cortrix: { endpoint: url + '/mcp', budgetMs: 2000 },
    llm: { baseUrl: url + '/llm', key: 'fixture' } });
  for (const query of ['甲', '乙']) {
    const result = await cortrix.query({ query });
    assert.equal(result.content[0].text, 'evidence for: ' + query);
  }
  assert.deepEqual(methods, ['initialize', 'notifications/initialized', 'tools/list', 'tools/call', 'tools/call']);
  const stalled = buildClients({ cortrix: { endpoint: url + '/stall', budgetMs: 200 } });
  await assert.rejects(stalled.cortrix.query({ query: 'timeout' }), { code: 'TIMEOUT' });
  await hangingClosed.promise;
  assert.equal((await llm.chatStream({ messages: [] })).fullText, '中文');
  let count = 0;
  await assert.rejects(realTransports.llm.stream(url + '/error', {}, {}, () => count++), { status: 503 });
  assert.equal(count, 0);
  const controller = new AbortController();
  let audio;
  await realTransports.tts.duplex(url.replace('http:', 'ws:'), 'fixture', {
    signal: controller.signal, onOpen() {}, onMessage(data) { audio = data; controller.abort(); },
  });
  await wsClosed.promise;
  assert.equal(wsAuth, 'Bearer fixture');
  assert.deepEqual(audio, Buffer.from([1, 2]));
  assert.equal(closed, true);
} finally {
  clearTimeout(watchdog); server.closeAllConnections(); server.close();
}
console.log('Node transport PASS: DSH 409 + 1MiB guard, MCP SSE before EOF + reuse + abort, LLM CRLF + 503, WS binary + cancellation');
