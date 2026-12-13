package com.turboio.addon.bridge;

import static com.turboio.addon.DshClient.*;
import static com.turboio.addon.bridge.BridgeProtocol.*;
import static java.nio.charset.StandardCharsets.UTF_8;

import java.io.InputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.WebSocket;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.cert.X509Certificate;
import java.time.Duration;
import java.util.*;
import java.util.concurrent.*;
import javax.net.ssl.*;

/** Run from the repository root with JDK 17. No device, real backend or preinstalled keys. */
public final class LocalWssServerTest {
    private static final int TIMEOUT = 8;
    private static final String BIG = "界".repeat(MAX_FRAME_BYTES / 3);
    private static final Map<String, Object> EMPTY = Map.of();

    private static void check(boolean value, String name) {
        if (!value) throw new AssertionError(name);
    }

    @SuppressWarnings("unchecked")
    private static Map<String, Object> object(Object value) {
        check(value instanceof Map, "expected JSON object");
        return (Map<String, Object>) value;
    }

    private static KeyStore fixture(char[] password) throws Exception {
        Path dir = Files.createTempDirectory("java-wss-test-");
        Path file = dir.resolve("temp.p12");
        try {
            String tool = System.getProperty("os.name").startsWith("Windows") ? "keytool.exe" : "keytool";
            ProcessBuilder pb = new ProcessBuilder(Path.of(System.getProperty("java.home"), "bin", tool).toString(),
                    "-genkeypair", "-alias", "test", "-keyalg", "EC", "-groupname", "secp256r1",
                    "-dname", "CN=localhost", "-ext", "SAN=IP:127.0.0.1", "-validity", "1",
                    "-keystore", file.toString(), "-storetype", "PKCS12", "-storepass:env", "WSS_TEST_PASS");
            pb.environment().put("WSS_TEST_PASS", new String(password));
            check(pb.inheritIO().start().waitFor() == 0, "temporary keytool fixture");
            KeyStore store = KeyStore.getInstance("PKCS12");
            try (InputStream in = Files.newInputStream(file)) { store.load(in, password); }
            return store;
        } finally {
            Files.deleteIfExists(file);
            Files.deleteIfExists(dir);
        }
    }

    private static final class Client implements WebSocket.Listener, AutoCloseable {
        final WebSocket ws;
        final BlockingQueue<Object> events = new LinkedBlockingQueue<>();
        final StringBuilder text = new StringBuilder();
        int id;

        Client(HttpClient http, URI url) throws Exception {
            ws = http.newWebSocketBuilder().buildAsync(url, this).get(TIMEOUT, TimeUnit.SECONDS);
        }

        public CompletionStage<?> onText(WebSocket socket, CharSequence data, boolean last) {
            text.append(data);
            if (last) {
                events.add(parseJsonObject(text.toString()));
                text.setLength(0);
            }
            socket.request(1);
            return null;
        }
        public CompletionStage<?> onPong(WebSocket socket, java.nio.ByteBuffer payload) {
            events.add("pong");
            socket.request(1);
            return null;
        }
        public CompletionStage<?> onClose(WebSocket socket, int status, String reason) {
            events.add(status);
            return null;
        }
        public void onError(WebSocket socket, Throwable error) { events.add(error); }
        public void close() { ws.abort(); }

        Object next() throws Exception {
            Object value = events.poll(TIMEOUT, TimeUnit.SECONDS);
            if (value instanceof Throwable failure) throw new AssertionError("WebSocket", failure);
            check(value != null, "response timeout");
            return value;
        }
        Map<String, Object> receive() throws Exception {
            var message = object(next());
            check("2.0".equals(message.get("jsonrpc")), "jsonrpc");
            return message;
        }
        void send(String value, boolean last) throws Exception {
            ws.sendText(value, last).get(TIMEOUT, TimeUnit.SECONDS);
        }
        String request(String method, Object params) {
            return stringifyJson(mapOf("jsonrpc", "2.0", "method", method, "params", params, "id", ++id));
        }
        Map<String, Object> call(String method, Object params) throws Exception {
            send(request(method, params), true);
            var response = receive();
            check(Objects.equals(response.get("id"), id), method + " id");
            return response;
        }
        Map<String, Object> result(String method, Object params) throws Exception {
            return object(call(method, params).get("result"));
        }
        Map<String, Object> error(String method, Object params, int code) throws Exception {
            var error = object(call(method, params).get("error"));
            check(Objects.equals(error.get("code"), code), method + " error " + code);
            return error;
        }
        String auth(Map<String, Object> pairing) throws Exception {
            var auth = result("auth.exchange", mapOf("pairToken", pairing.get("pairToken")));
            check(Objects.equals(auth.get("protocolVersion"), 1), "auth version");
            return UUID.fromString((String) auth.get("sessionToken")).toString();
        }
    }

    private static final CountDownLatch started = new CountDownLatch(1), interrupted = new CountDownLatch(1);

    private static LocalWssBridge mocks() {
        return new LocalWssBridge(new LocalWssBridge.DshPort() {
            public List<Map<String, Object>> listTargets() { return List.of(mapOf("name", "mock")); }
            public Map<String, Object> dispatch(Map<String, Object> p) { return mapOf("answer", p.get("task")); }
            public Map<String, Object> status(Map<String, Object> p) { return mapOf("state", "ok"); }
            public Map<String, Object> aliasesSync(Map<String, Object> p) { return mapOf("sync", true); }
        }, new LocalWssBridge.KbPort() {
            public Map<String, Object> namespaces() { return mapOf("namespaces", List.of("mock")); }
            public Map<String, Object> query(Map<String, Object> p) { return mapOf("content", p.get("query")); }
            public Map<String, Object> codexQuery(Map<String, Object> p) { return mapOf("codex", true); }
        }, (p, sink) -> {
            if (p.containsKey("overflow")) {
                String text = "界".repeat(24000);
                sink.onDelta(text); sink.onDelta(text);
            } else if (p.containsKey("block")) {
                started.countDown();
                try { new CountDownLatch(1).await(TIMEOUT * 2, TimeUnit.SECONDS); }
                catch (InterruptedException stop) { interrupted.countDown(); Thread.currentThread().interrupt(); }
            } else { sink.onDelta("你"); sink.onDelta("好"); }
        },
        p -> mapOf("wavBase64", p.containsKey("large") ? "A".repeat(MAX_FRAME_BYTES) : "UklGRg=="),
        p -> mapOf("spoken", p.get("text")),
        p -> {
            if (p.containsKey("io")) throw new java.io.UncheckedIOException(new java.io.IOException("private"));
            if (p.containsKey("fail")) throw new IllegalStateException("private handler details");
            if (p.containsKey("length")) return mapOf("history", "a".repeat((int) p.get("length")));
            return mapOf("history", true);
        });
    }

    private static void stream(Client c, Map<String, Object> params) throws Exception {
        c.send(c.request("llm.chat.stream", params), true);
        Object task = params.get("taskId");
        for (String delta : List.of("你", "好", "")) {
            var event = c.receive();
            check(!event.containsKey("id"), "notification must not have id");
            check((delta.isEmpty() ? "llm.done" : "llm.delta").equals(event.get("method")), "event order");
            var p = object(event.get("params"));
            if (task == null) task = p.get("taskId");
            check(task instanceof String && !((String) task).isEmpty() && task.equals(p.get("taskId")), "taskId");
            if (!delta.isEmpty()) check(delta.equals(p.get("delta")), "delta");
        }
        check(c.receive().equals(rpcResult(c.id, mapOf("taskId", task, "fullText", "你好"))), "stream result");
    }

    private static void ports(Client c, LocalWssBridge bridge, Map<String, Object> contract) throws Exception {
        var caps = c.result("sys.capabilities", EMPTY);
        check(caps.get("protocolVersion").equals(contract.get("protocolVersion"))
                && caps.get("maxFrameBytes").equals(contract.get("maxFrameBytes"))
                && caps.get("namespaces").equals(contract.get("namespaces"))
                && "wss".equals(caps.get("transport")) && Boolean.FALSE.equals(caps.get("skeleton")), "capabilities");
        var live = new HashSet<Object>();
        for (Object group : object(contract.get("methods")).values()) live.addAll((List<?>) group);
        live.removeAll(List.of("sys.ping", "sys.capabilities", "auth.exchange"));
        var reuse = object(contract.get("reuse"));
        object(contract.get("compatAliases")).forEach((alias, canonical) -> {
            live.add(alias);
            reuse.put(alias, reuse.get(canonical));
        });
        check(live.equals(new HashSet<>((List<?>) caps.get("liveMethods"))), "live registry");
        check(reuse.keySet().equals(new HashSet<>((List<?>) caps.get("reuseMethods"))), "reuse registry");
        reuse.forEach((name, value) -> check(value.equals(bridge.reuseSource(name)), name));
        check(c.result("dsh.list_targets", EMPTY).get("targets").equals(List.of(mapOf("name", "mock"))), "targets");
        check(c.result("dsh.dispatch", mapOf("task", "测试")).equals(mapOf("answer", "测试")), "dispatch");
        check(c.result("dsh.status", EMPTY).equals(mapOf("state", "ok")), "status");
        check(c.result("dsh.aliases.sync", EMPTY).equals(mapOf("sync", true)), "aliases");
        check(c.result("kb.namespaces", EMPTY).equals(mapOf("namespaces", List.of("mock"))), "namespaces");
        check(c.result("kb.query", mapOf("query", "Q")).equals(mapOf("content", "Q")), "query");
        check(c.result("codex_kb.query", EMPTY).equals(mapOf("codex", true)), "codex");
        check(c.result("tts.synthesize", EMPTY).equals(mapOf("wavBase64", "UklGRg==")), "cloud");
        for (String m : List.of("local_tts.speak", "tts.speak")) {
            check(c.result(m, mapOf("text", "Hi")).equals(mapOf("spoken", "Hi")), m);
        }
        check(c.result("proactive_history.query", EMPTY).equals(mapOf("history", true)), "history");
        stream(c, mapOf("taskId", "known"));
        stream(c, EMPTY);
        System.out.println("PASS contract capabilities, all six mock ports, alias, ordered delta/done and taskId");
    }

    private static void errors(Client c) throws Exception {
        c.send("{", true);
        check(object(c.receive().get("error")).get("code").equals(ERR_PARSE_ERROR), "parse");
        c.send("{}", true);
        check(object(c.receive().get("error")).get("code").equals(ERR_INVALID_REQUEST), "request");
        c.error("unknown", EMPTY, ERR_METHOD_NOT_FOUND);
        c.error("dsh.dispatch", List.of(), ERR_INVALID_PARAMS);
        var failure = c.error("proactive_history.query", mapOf("fail", true), ERR_INTERNAL_ERROR);
        check(!failure.toString().contains("private"), "redact backend exceptions");
        var io = c.error("proactive_history.query", mapOf("io", true), ERR_INTERNAL_ERROR);
        check(!io.toString().contains("private"), "redact backend IO");
        check(c.result("sys.ping", EMPTY).get("pong").equals(true), "connection survives backend IO");
    }

    private static void limits(Client c) throws Exception {
        int overhead = stringifyJson(rpcResult(c.id + 1, mapOf("history", ""))).getBytes(UTF_8).length;
        int length = MAX_FRAME_BYTES - overhead;
        var output = c.result("proactive_history.query", mapOf("length", length));
        check("a".repeat(length).equals(output.get("history")), "exactly 128KiB response");
        String msg = c.request("sys.ping", EMPTY);
        int pad = MAX_FRAME_BYTES - msg.getBytes(UTF_8).length;
        String exact = msg + " ".repeat(pad);
        c.send(exact, true);
        check(c.receive().equals(rpcResult(c.id, mapOf("pong", true))), "exactly 128KiB");
        c.send(exact.substring(0, 60000), false);
        c.send(exact.substring(60000), true);
        check(c.receive().equals(rpcResult(c.id, mapOf("pong", true))), "fragmented 128KiB");
        c.send(exact.substring(0, 60000), false);
        c.send(exact.substring(60000) + " ", true);
        check(object(c.receive().get("error")).get("code").equals(ERR_FRAME_TOO_LARGE), "fragment limit");
        check(c.next().equals(1009), "fragment close");
    }

    public static void main(String[] args) throws Exception {
        var contract = parseJsonObject(Files.readString(Path.of("gateway/protocol-contract.json")));
        char[] password = UUID.randomUUID().toString().toCharArray();
        KeyStore store = fixture(password);
        X509Certificate leaf = (X509Certificate) store.getCertificate("test");
        var keys = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        keys.init(store, password);
        var tls = SSLContext.getInstance("TLS");
        tls.init(keys.getKeyManagers(), null, null);
        var trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        trust.init(store);
        var clientTls = SSLContext.getInstance("TLS");
        clientTls.init(null, trust.getTrustManagers(), null);
        var http = HttpClient.newBuilder().sslContext(clientTls).connectTimeout(Duration.ofSeconds(TIMEOUT))
                .proxy(HttpClient.Builder.NO_PROXY).build();
        var expired = new LocalWssBridge.PairingSession(System.nanoTime() - TimeUnit.MINUTES.toNanos(5));
        check(expired.exchange(expired.currentPairToken()) == null, "expired pairing");
        var bridge = mocks();
        URI url;
        try (var server = LocalWssServer.listen(tls, leaf, bridge)) {
            var pair = server.pairing();
            url = URI.create((String) pair.get("url"));
            check(pairingValid(pair) && pair.keySet().equals(new HashSet<>((List<?>) contract.get("pairingFields")))
                    && "loopback".equals(pair.get("scope")) && "wss".equals(url.getScheme()) && url.getPort() > 0
                    && "127.0.0.1".equals(url.getHost()) && "/cheater-gw".equals(url.getPath()), "pairing payload");
            try (var socket = (SSLSocket) clientTls.getSocketFactory().createSocket(url.getHost(), url.getPort())) {
                socket.setSoTimeout(5000);
                socket.startHandshake();
                byte[] der = socket.getSession().getPeerCertificates()[0].getEncoded();
                String pin = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(der));
                check(pin.equals(pair.get("certificateSha256")), "leaf DER pin");
            }
            try (var first = new Client(http, url); var second = new Client(http, url)) {
                check(first.result("sys.ping", EMPTY).equals(mapOf("pong", true)), "pre-auth ping");
                first.error("sys.capabilities", EMPTY, ERR_UNAUTHORIZED);
                first.error("auth.exchange", mapOf("pairToken", "wrong"), ERR_PAIRING_INVALID);
                String session = first.auth(pair);
                var old = mapOf("pairToken", pair.get("pairToken"));
                first.error("auth.exchange", old, ERR_PAIRING_INVALID);
                second.error("auth.exchange", old, ERR_PAIRING_INVALID);
                second.error("dsh.dispatch", mapOf("sessionToken", session), ERR_UNAUTHORIZED);
                check(!second.auth(server.pairing()).equals(session), "independent sessions");
                System.out.println("PASS loopback WSS, negotiated leaf DER, TTL, replay, rotation, connection isolation");
                ports(first, bridge, contract);
                errors(first);
                limits(first);
                second.error("tts.synthesize", mapOf("large", true), ERR_FRAME_TOO_LARGE);
                check(second.next().equals(1009), "oversized output close");
            }
            try (var stream = new Client(http, url)) {
                stream.auth(server.pairing());
                stream.send(stream.request("llm.chat.stream", mapOf("overflow", true)), true);
                for (int i = 0; i < 2; i++) check("llm.delta".equals(stream.receive().get("method")), "delta");
                check(object(stream.receive().get("error")).get("code").equals(ERR_FRAME_TOO_LARGE), "no premature done");
                check(stream.next().equals(1009), "stream limit close");
            }
            try (var blocked = new Client(http, url)) {
                blocked.auth(server.pairing());
                blocked.send(blocked.request("llm.chat.stream", mapOf("block", true)), true);
                check(started.await(TIMEOUT, TimeUnit.SECONDS), "business call started");
                blocked.ws.sendPing(java.nio.ByteBuffer.wrap(new byte[]{1})).join();
                check(blocked.next().equals("pong"), "ping during business call");
                blocked.ws.sendClose(1000, "done").join();
                check(blocked.next().equals(1000), "close during business call");
                check(interrupted.await(TIMEOUT, TimeUnit.SECONDS), "worker interrupted");
            }
            System.out.println("PASS stream overflow without done, concurrent Ping/Close, backend IO error isolation");
            try (var large = new Client(http, url)) {
                large.send(BIG + "界", true);
                check(object(large.receive().get("error")).get("code").equals(ERR_FRAME_TOO_LARGE), "UTF-8 limit");
                check(large.next().equals(1009), "oversized input close");
            }
            try (var normal = new Client(http, url)) {
                normal.ws.sendClose(1000, "done").get(TIMEOUT, TimeUnit.SECONDS);
                check(normal.next().equals(1000), "normal WebSocket close");
            }
            System.out.println("PASS RPC errors, exact/fragmented 128KiB, oversized UTF-8 input and serialized output, 1009");
        }
        try (Socket socket = new Socket()) {
            socket.connect(new InetSocketAddress(url.getHost(), url.getPort()), 2000);
            throw new AssertionError("listener still open");
        } catch (java.net.ConnectException expected) { }
        var empty = new LocalWssBridge(null, null, null, null, null, null);
        try (var skeleton = LocalWssServer.listen(tls, leaf, empty);
             var c = new Client(http, URI.create((String) skeleton.pairing().get("url")))) {
            c.auth(skeleton.pairing());
            var caps = c.result("sys.capabilities", EMPTY);
            check(caps.get("liveMethods").equals(List.of()) && caps.get("skeleton").equals(true), "no ports");
            var error = c.error("tts.speak", EMPTY, ERR_NOT_IMPLEMENTED);
            check(object(error.get("data")).get("reuse").equals(empty.reuseSource("local_tts.speak")), "reuse hint");
            c.error("codex_kb.query", EMPTY, ERR_NOT_IMPLEMENTED);
            skeleton.close();
            Object event = c.events.poll(TIMEOUT, TimeUnit.SECONDS);
            check(event instanceof Integer || event instanceof Throwable, "active client closed");
        }
        System.out.println("PASS missing ports, cleanup, LocalWssServerTest");
    }
}
