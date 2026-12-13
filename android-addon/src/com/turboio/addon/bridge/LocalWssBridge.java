package com.turboio.addon.bridge;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

/**
 * Mode-3 (same-device fusion) Local WSS Bridge routing core.
 *
 * The Park RPK connects over wss://127.0.0.1:&lt;port&gt; to this bridge running inside the
 * Cheater-IO 1.1.0+ fused host. It speaks the SAME JSON-RPC protocol as the PC/NAS gateway
 * (BridgeProtocol mirrors gateway/protocol.mjs) but additionally exposes the mode-3-only
 * capabilities the pure gateway cannot reach: local_tts.speak (VoiceSpeech on-device TTS),
 * proactive_history.query (CeLifelog) and dsh.aliases.sync (DshAliasRegistry).
 *
 * This class is the PURE routing/auth core: no sockets, no host imports, no Android framework.
 * LocalWssServer supplies TLS and connection state. Real Android port bindings remain host-owned.
 */
public final class LocalWssBridge {

    /** Ports are bound to the real android-addon modules by the host wiring (task-13). */
    public interface DshPort {
        List<Map<String, Object>> listTargets();
        Map<String, Object> dispatch(Map<String, Object> args);
        Map<String, Object> status(Map<String, Object> args);
        Map<String, Object> aliasesSync(Map<String, Object> args);
    }
    public interface KbPort {
        Map<String, Object> namespaces();
        Map<String, Object> query(Map<String, Object> args);
        Map<String, Object> codexQuery(Map<String, Object> args);
    }
    /** Deliver deltas synchronously in order before returning. */
    public interface LlmPort { void chatStream(Map<String, Object> args, DeltaSink sink); }
    public interface CloudTtsPort { Map<String, Object> synthesize(Map<String, Object> args); }
    public interface LocalTtsPort { Map<String, Object> speak(Map<String, Object> args); }
    public interface ProactiveHistoryPort { Map<String, Object> query(Map<String, Object> args); }
    public interface DeltaSink { void onDelta(String text); }

    private final DshPort dsh; private final KbPort kb; private final LlmPort llm;
    private final CloudTtsPort cloudTts; private final LocalTtsPort localTts; private final ProactiveHistoryPort history;
    // Mirror contract.reuse plus compatAliases. The JVM test checks this table against the JSON.
    private final Map<String, String> reuse = new LinkedHashMap<>();
    private final List<String> live = new ArrayList<>();

    public LocalWssBridge(DshPort dsh, KbPort kb, LlmPort llm, CloudTtsPort cloudTts, LocalTtsPort localTts, ProactiveHistoryPort history) {
        this.dsh = dsh; this.kb = kb; this.llm = llm; this.cloudTts = cloudTts; this.localTts = localTts; this.history = history;
        register(dsh, "dsh/DshClient.java", "dsh.list_targets", "dsh.dispatch", "dsh.status");
        register(dsh, "dsh/DshAliasRegistry.java (mode3)", "dsh.aliases.sync");
        register(kb, "assistant/CortrixClient.java + knowledge-bridge/server.mjs", "kb.namespaces", "kb.query");
        register(llm, "assistant/ModelCall.java", "llm.chat.stream");
        register(cloudTts, "captions/CloudTts.java", "tts.synthesize");
        register(localTts, "voice/VoiceSpeech.java (mode3)", "local_tts.speak", "tts.speak");
        register(history, "ce/CeLifelog.java (mode3)", "proactive_history.query");
        register(kb, null, "codex_kb.query");
    }

    private void register(Object port, String source, String... methods) {
        for (String method : methods) {
            if (source != null) reuse.put(method, source);
            if (port != null) live.add(method);
        }
    }

    List<String> liveMethods() { return Collections.unmodifiableList(live); }
    List<String> reuseMethods() { return new ArrayList<>(reuse.keySet()); }
    String reuseSource(String method) { return reuse.get(method); }

    /** Methods only reachable in mode 3 (on-device host), never via the pure PC/NAS gateway. */
    public static boolean isMode3Method(String method) {
        return "local_tts.speak".equals(method) || "tts.speak".equals(method)
                || "proactive_history.query".equals(method) || "dsh.aliases.sync".equals(method);
    }

    public static List<String> mode3Methods() {
        List<String> m = new ArrayList<>();
        m.add("local_tts.speak"); m.add("proactive_history.query"); m.add("dsh.aliases.sync");
        return m;
    }

    /**
     * Pure JSON-RPC routing. Returns a result map (caller wraps with BridgeProtocol.rpcResult)
     * or throws BridgeError carrying a protocol error code. Streaming llm.chat.stream pushes
     * deltas to the sink and returns the accumulated full text.
     */
    public Map<String, Object> route(String method, Map<String, Object> params, DeltaSink sink) throws BridgeError {
        if (!live.contains(method) && (reuse.containsKey(method) || "codex_kb.query".equals(method))) {
            throw new BridgeError(BridgeProtocol.ERR_NOT_IMPLEMENTED, "backend not configured");
        }
        Map<String, Object> p = params == null ? new LinkedHashMap<>() : params;
        switch (method) {
            case "dsh.list_targets": { Map<String, Object> r = new LinkedHashMap<>(); r.put("targets", dsh.listTargets()); return r; }
            case "dsh.dispatch": return dsh.dispatch(p);
            case "dsh.status": return dsh.status(p);
            case "dsh.aliases.sync": return dsh.aliasesSync(p);
            case "kb.namespaces": return kb.namespaces();
            case "kb.query": return kb.query(p);
            case "codex_kb.query": return kb.codexQuery(p);
            case "llm.chat.stream": {
                final StringBuilder full = new StringBuilder();
                try {
                    llm.chatStream(p, text -> {
                        if (text.length() > BridgeProtocol.MAX_FRAME_BYTES - full.length()) throw new StreamLimit();
                        full.append(text);
                        if (sink != null) sink.onDelta(text);
                    });
                } catch (StreamLimit overflow) {
                    throw new BridgeError(BridgeProtocol.ERR_FRAME_TOO_LARGE, "stream exceeds 128KiB");
                }
                Map<String, Object> r = new LinkedHashMap<>(); r.put("fullText", full.toString()); return r;
            }
            case "tts.synthesize": return cloudTts.synthesize(p);
            case "tts.speak":
            case "local_tts.speak": return localTts.speak(p);
            case "proactive_history.query": return history.query(p);
            default: throw new BridgeError(BridgeProtocol.ERR_METHOD_NOT_FOUND, "unknown method: " + method);
        }
    }

    /** One-time pairing token exchange, mirroring gateway auth.exchange (pure state). */
    public static final class PairingSession {
        private static final long TTL_NANOS = TimeUnit.MINUTES.toNanos(5);
        private final long issued;
        private String pairToken = UUID.randomUUID().toString();
        private String sessionToken;
        public PairingSession() { this(System.nanoTime()); }
        PairingSession(long issued) { this.issued = issued; }
        boolean expired() { return System.nanoTime() - issued >= TTL_NANOS; }
        public synchronized String currentPairToken() { return pairToken; }
        public synchronized boolean isAuthed() { return sessionToken != null; }
        public synchronized String sessionToken() { return sessionToken; }
        /** Returns sessionToken on success, null when the token is invalid/already used. Rotates the token. */
        public String exchange(String presented) {
            synchronized (this) {
                if (isAuthed() || expired() || !pairToken.equals(presented)) return null;
                sessionToken = UUID.randomUUID().toString();
                pairToken = UUID.randomUUID().toString();
                return sessionToken;
            }
        }
    }

    private static final class StreamLimit extends RuntimeException { }

    /** Protocol error with a BridgeProtocol code. */
    public static final class BridgeError extends Exception {
        public final int code;
        public BridgeError(int code, String message) { super(message); this.code = code; }
    }
}
