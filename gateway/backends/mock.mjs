// In-process mock backends for the loopback selftest (no real endpoints/credentials).
// Each mock honours the same wire contract as the real transport so routing is exercised end-to-end.
export function mockDshTransport() {
  const sessions = new Map();
  return { async send(method, url, token, body) {
    const sessionId = url.split('/sessions/')[1]?.split('/')[0];
    if (method === 'POST' && url.endsWith('/create-and-start')) {
      const id = 'sess-' + (sessions.size + 1);
      sessions.set(id, body);
      return { data: { session: { id } } };
    }
    if (!sessions.has(sessionId)) throw new Error('unknown session');
    if (method === 'POST' && url.endsWith('/runtime/messages')) {
      sessions.set(sessionId, body);
      return { sessionId };
    }
    if (method === 'GET' && url.includes('/timeline')) {
      const { content, clientMessageId } = sessions.get(sessionId);
      return { sessionId, hasMore: false, items: [
        { role: 'user', type: 'message', source: { clientMessageId } },
        { role: 'assistant', type: 'message', status: 'done', content: 'echo: ' + content },
      ] };
    }
    if (method === 'GET' && url.endsWith('/runtime/state')) return { state: { sessionId, runtimeId: 'r', status: 'idle' } };
    throw new Error('mock dsh: unhandled ' + url);
  } };
}
export function mockCortrixTransport() {
  const tools = [{ name: 'cortrix_list_namespaces' }, { name: 'cortrix_query' }];
  return { async post(endpoint, headers, body) {
    const ok = (result, headers = {}) => ({ code: 200, headers, json: { jsonrpc: '2.0', id: body.id, result } });
    if (body.method === 'initialize') return ok({ protocolVersion: '2025-03-26', capabilities: {} }, { 'mcp-session-id': 'mcp-mock-1' });
    if (headers['Mcp-Session-Id'] !== 'mcp-mock-1') throw new Error('missing MCP session');
    if (body.method === 'notifications/initialized') return { code: 202, headers: {}, text: '' };
    if (body.method === 'tools/list') return ok({ tools });
    const result = data => ok({ structuredContent: { data, meta: { category: 'success' } } });
    if (body.method === 'tools/call' && body.params.name === 'cortrix_list_namespaces') {
      return result({ namespaces: [{ namespace: 'kb' }, { namespace: 'notes' }], total: 2 });
    }
    if (body.method === 'tools/call' && body.params.name === 'cortrix_query') {
      return result({ results: [{ namespace: 'kb', doc_id: 'doc', source_path: 'fixture.md',
        evidence: [{ kind: 'parent', text: 'evidence for: ' + body.params.arguments.query }] }] });
    }
    throw new Error('mock cortrix: unhandled ' + body.method);
  } };
}
export function mockLlmTransport() {
  return { async stream(url, headers, body, onEvent) {
    const words = ('mock answer to ' + (body.messages?.[0]?.content || '')).split(' ');
    for (const w of words) onEvent(JSON.stringify({ choices: [{ delta: { content: w + ' ' } }] }));
    onEvent('[DONE]'); return { status: 200 };
  } };
}
export function mockTtsTransport() {
  return { duplex(url, key, { onOpen, onMessage }) {
    return new Promise((resolve) => {
      const send = (s) => { const j = JSON.parse(s); const a = j.header.action;
        // R06: server->client events use header.EVENT (not header.action).
        if (a === 'run-task') { onMessage(JSON.stringify({ header: { event: 'task-started', task_id: j.header.task_id } }), send, close); }
        else if (a === 'continue-task') { const n = (j.payload.input.text || '').length; onMessage(Buffer.alloc(n * 2, 7), send, close); }
        else if (a === 'finish-task') { onMessage(JSON.stringify({ header: { event: 'task-finished', task_id: j.header.task_id } }), send, close); }
      };
      const close = () => resolve();
      onOpen(send);
    });
  } };
}
export function mockTransports() { return { dsh: mockDshTransport(), cortrix: mockCortrixTransport(), llm: mockLlmTransport(), tts: mockTtsTransport() }; }
export const mockConfig = {
  dsh: { baseUrl: 'https://dsh.mock.local', token: 'fixture', targets: [{
    alias: 'desk', connectorId: 'c', projectId: 'p', runtimeId: 'r',
    model: 'dsh:model:WyJtYWdwaWUiLCJncm91cC9zbWFydC1zcGxpdCIsbnVsbF0', permission: 'dsh:permission:cmVhZC1vbmx5',
  }] },
  cortrix: { endpoint: 'https://cortrix.mock.local/mcp', bearerToken: 'mock-kb' },
  llm: { baseUrl: 'https://llm.mock.local/v1/chat/completions', key: 'mock-llm' },
  tts: { endpoint: 'wss://dashscope.aliyuncs.com/api-ws/v1/inference', key: 'mock-tts' },
};
