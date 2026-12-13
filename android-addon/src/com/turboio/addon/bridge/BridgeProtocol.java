package com.turboio.addon.bridge;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Mode-3 fusion bridge protocol constants — single source of truth mirrors gateway/protocol.mjs
 * and gateway/protocol-contract.json. Pure Java, no host dependencies (static/unit-testable).
 * The Node contract test (tests/LocalWssBridgeContractTest.mjs) asserts these stay in sync.
 */
public final class BridgeProtocol {
    private BridgeProtocol() {}

    public static final int PROTOCOL_VERSION = 1;
    public static final int MAX_FRAME_BYTES = 128 * 1024;
    public static final String[] NAMESPACES = {"dsh", "llm", "cortrix", "codex_kb", "local_tts", "proactive_history"};

    public static final int ERR_PARSE_ERROR = -32700;
    public static final int ERR_INVALID_REQUEST = -32600;
    public static final int ERR_METHOD_NOT_FOUND = -32601;
    public static final int ERR_INVALID_PARAMS = -32602;
    public static final int ERR_INTERNAL_ERROR = -32603;
    public static final int ERR_FRAME_TOO_LARGE = -32001;
    public static final int ERR_UNAUTHORIZED = -32002;
    public static final int ERR_PAIRING_INVALID = -32003;
    public static final int ERR_NOT_IMPLEMENTED = -32004;

    public static final String[] PAIRING_FIELDS = {"v", "url", "certificateSha256", "pairToken", "scope"};
    public static final String[] SCOPES = {"lan", "loopback", "wan"};

    public static Map<String, Object> rpcResult(Object id, Map<String, Object> result) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("jsonrpc", "2.0"); m.put("id", id); m.put("result", result);
        return m;
    }

    public static Map<String, Object> rpcError(Object id, int code, String message) {
        Map<String, Object> err = new LinkedHashMap<>();
        err.put("code", code); err.put("message", message);
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("jsonrpc", "2.0"); m.put("id", id); m.put("error", err);
        return m;
    }

    public static boolean frameWithinLimit(int byteCount) { return byteCount >= 0 && byteCount <= MAX_FRAME_BYTES; }

    /** Mirrors gateway validatePairingPayload: v==1, ws(s) url, 64-hex cert sha, non-empty token, known scope. */
    public static boolean pairingValid(Map<String, Object> p) {
        if (p == null) return false;
        Object v = p.get("v");
        if (!(v instanceof Number) || ((Number) v).doubleValue() != PROTOCOL_VERSION) return false; // N01: exact integer 1, reject 1.5
        Object url = p.get("url");
        if (!(url instanceof String) || !(((String) url).startsWith("wss://") || ((String) url).startsWith("ws://"))) return false;
        Object sha = p.get("certificateSha256");
        if (!(sha instanceof String) || !isHex64((String) sha)) return false;
        Object tok = p.get("pairToken");
        if (!(tok instanceof String) || ((String) tok).isEmpty()) return false;
        Object scope = p.get("scope");
        if (!(scope instanceof String)) return false;
        for (String s : SCOPES) if (s.equals(scope)) return true;
        return false;
    }

    private static boolean isHex64(String s) {
        if (s.length() != 64) return false;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
        }
        return true;
    }
}