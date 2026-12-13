package com.turboio.addon.bridge;

import static com.turboio.addon.DshClient.mapOf;
import static com.turboio.addon.DshClient.parseJsonObject;
import static com.turboio.addon.DshClient.stringifyJson;
import static com.turboio.addon.bridge.BridgeProtocol.*;
import static java.nio.charset.StandardCharsets.US_ASCII;
import static java.nio.charset.StandardCharsets.UTF_8;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.net.InetAddress;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.cert.Certificate;
import java.security.cert.X509Certificate;
import java.util.Arrays;
import java.util.Base64;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;

/** Same-device gateway. The host supplies key material, business ports and lifecycle. */
public final class LocalWssServer implements Closeable {
    private static final int MAX_CONNECTIONS = 8;
    private static final String PATH = "/cheater-gw";
    private final SSLServerSocket listener;
    private final X509Certificate leaf;
    private final String fingerprint;
    private final LocalWssBridge bridge;
    private final Set<SSLSocket> clients = new HashSet<>();
    private final ExecutorService workers = Executors.newFixedThreadPool(MAX_CONNECTIONS);
    private LocalWssBridge.PairingSession pending = new LocalWssBridge.PairingSession();

    public static LocalWssServer listen(SSLContext tls, X509Certificate leaf, LocalWssBridge bridge)
            throws IOException, GeneralSecurityException {
        LocalWssServer server = new LocalWssServer(tls, leaf, bridge);
        new Thread(server::acceptLoop, "local-wss-accept").start();
        return server;
    }

    private LocalWssServer(SSLContext tls, X509Certificate leaf, LocalWssBridge bridge)
            throws IOException, GeneralSecurityException {
        this.bridge = Objects.requireNonNull(bridge);
        this.leaf = Objects.requireNonNull(leaf);
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(leaf.getEncoded());
        StringBuilder hex = new StringBuilder();
        for (byte b : digest) hex.append(String.format(Locale.ROOT, "%02x", b & 255));
        fingerprint = hex.toString();
        listener = (SSLServerSocket) tls.getServerSocketFactory().createServerSocket(
                0, MAX_CONNECTIONS, InetAddress.getByName("127.0.0.1"));
    }

    /** Only share this payload through the trusted local pairing UI. */
    public synchronized Map<String, Object> pairing() {
        if (listener.isClosed()) throw new IllegalStateException("server closed");
        if (pending.expired()) pending = new LocalWssBridge.PairingSession();
        return mapOf("v", PROTOCOL_VERSION, "url", "wss://127.0.0.1:" + listener.getLocalPort() + PATH,
                "certificateSha256", fingerprint, "pairToken", pending.currentPairToken(), "scope", "loopback");
    }

    private synchronized String exchange(Object token) {
        if (listener.isClosed() || !(token instanceof String)) return null;
        String session = pending.exchange((String) token);
        if (session != null) pending = new LocalWssBridge.PairingSession();
        return session;
    }

    private void acceptLoop() {
        try {
            while (!listener.isClosed()) {
                SSLSocket socket = (SSLSocket) listener.accept();
                synchronized (this) {
                    if (listener.isClosed() || clients.size() >= MAX_CONNECTIONS) {
                        closeQuietly(socket);
                        continue;
                    }
                    clients.add(socket);
                    workers.execute(() -> serve(socket));
                }
            }
        } catch (IOException stopped) {
            close();
        }
    }

    private void serve(SSLSocket socket) {
        try (SSLSocket peer = socket) {
            peer.setSoTimeout(10000);
            peer.startHandshake();
            Certificate[] chain = peer.getSession().getLocalCertificates();
            if (chain == null || chain.length == 0 || !leaf.equals(chain[0])) return;
            DataInputStream in = new DataInputStream(new BufferedInputStream(peer.getInputStream()));
            DataOutputStream out = new DataOutputStream(peer.getOutputStream());
            if (!upgrade(in, out)) return;
            peer.setSoTimeout(60000);
            new Connection(in, out, peer).run();
        } catch (IOException | GeneralSecurityException disconnected) {
            // Isolate failed handshakes, timeouts and disconnects from the accept loop.
        } finally {
            synchronized (this) { clients.remove(socket); }
        }
    }

    @Override public synchronized void close() {
        closeQuietly(listener);
        for (SSLSocket client : clients) closeQuietly(client);
        workers.shutdownNow();
    }

    private static void closeQuietly(Closeable socket) {
        try { socket.close(); } catch (IOException ignored) { }
    }

    private static boolean upgrade(DataInputStream in, DataOutputStream out)
            throws IOException, GeneralSecurityException {
        StringBuilder request = new StringBuilder();
        while (request.length() < 8192) {
            request.append((char) in.readUnsignedByte());
            if (request.indexOf("\r\n\r\n", request.length() - 4) >= 0) break;
        }
        if (!request.toString().endsWith("\r\n\r\n")) return false;
        String[] lines = request.toString().split("\r\n");
        if (!("GET " + PATH + " HTTP/1.1").equals(lines[0])) return false;
        Map<String, String> headers = new HashMap<>();
        for (int i = 1; i < lines.length; i++) {
            int sep = lines[i].indexOf(':');
            if (sep <= 0) return false;
            String name = lines[i].substring(0, sep).toLowerCase(Locale.ROOT);
            if (headers.put(name, lines[i].substring(sep + 1).trim()) != null) return false;
        }
        String key = headers.get("sec-websocket-key");
        if (!"websocket".equalsIgnoreCase(headers.get("upgrade"))
                || !"13".equals(headers.get("sec-websocket-version"))
                || !headers.containsKey("host") || !headers.containsKey("connection")
                || !Arrays.asList(headers.get("connection").toLowerCase(Locale.ROOT).split("\\s*,\\s*")).contains("upgrade")
                || key == null || !key.matches("[A-Za-z0-9+/]{22}==")) return false;
        byte[] challenge = (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").getBytes(US_ASCII);
        String accept = Base64.getEncoder().encodeToString(MessageDigest.getInstance("SHA-1").digest(challenge));
        out.writeBytes("HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n"
                + "Sec-WebSocket-Accept: " + accept + "\r\n\r\n");
        out.flush();
        return true;
    }

    private static final class WriteFailure extends RuntimeException {
        WriteFailure(IOException cause) { super(cause); }
    }

    private final class Connection {
        private final SSLSocket peer;
        private boolean closing;
        // Keep application requests ordered while the reader handles Ping and Close.
        private final ThreadPoolExecutor requests = new ThreadPoolExecutor(1, 1, 0L,
                TimeUnit.MILLISECONDS, new ArrayBlockingQueue<Runnable>(8));
        private final DataInputStream in;
        private final DataOutputStream out;
        private boolean authenticated;

        Connection(DataInputStream in, DataOutputStream out, SSLSocket peer) {
            this.peer = peer;
            this.in = in;
            this.out = out;
        }

        void run() throws IOException {
            try { readFrames(); }
            finally { requests.shutdownNow(); }
        }

        private void readFrames() throws IOException {
            ByteArrayOutputStream message = new ByteArrayOutputStream();
            boolean fragmented = false;
            while (true) {
                int first = in.readUnsignedByte(), second = in.readUnsignedByte();
                int opcode = first & 15, size = second & 127;
                boolean fin = (first & 128) != 0, control = opcode >= 8;
                if ((first & 112) != 0 || (second & 128) == 0
                        || (control && (!fin || size > 125 || opcode > 10))
                        || (!control && opcode != (fragmented ? 0 : 1))) {
                    closeFrame(opcode == 2 ? 1003 : 1002);
                    return;
                }
                long length = size == 127 ? in.readLong() : size == 126 ? in.readUnsignedShort() : size;
                if ((size == 127 && length < 65536) || (size == 126 && length < 126)) {
                    closeFrame(1002);
                    return;
                }
                if (!control && length > MAX_FRAME_BYTES - message.size()) {
                    send(rpcError(null, ERR_FRAME_TOO_LARGE, "frame exceeds 128KiB"));
                    closeFrame(1009);
                    return;
                }
                byte[] mask = new byte[4], payload = new byte[(int) length];
                in.readFully(mask);
                in.readFully(payload);
                for (int i = 0; i < payload.length; i++) payload[i] ^= mask[i % 4];
                if (opcode == 8) {
                    if (payload.length == 1) closeFrame(1002);
                    else frame(8, payload);
                    return;
                }
                if (opcode == 9) frame(10, payload);
                if (control) continue;
                message.write(payload);
                fragmented = !fin;
                if (fragmented) continue;
                try {
                    String text = UTF_8.newDecoder().decode(ByteBuffer.wrap(message.toByteArray())).toString();
                    requests.execute(() -> {
                        try { handle(text); }
                        catch (IOException disconnected) { closeQuietly(peer); }
                    });
                } catch (RejectedExecutionException busy) {
                    closeFrame(1013);
                    return;
                } catch (CharacterCodingException invalid) {
                    closeFrame(1007);
                    return;
                }
                message.reset();
            }
        }

        private void closeFrame(int code) throws IOException {
            frame(8, new byte[]{(byte) (code >> 8), (byte) code});
        }

        private synchronized void frame(int opcode, byte[] bytes) throws IOException {
            if (closing) throw new IOException("connection closing");
            if (opcode == 8) closing = true;
            out.writeByte(128 | opcode);
            if (bytes.length < 126) out.writeByte(bytes.length);
            else if (bytes.length <= 65535) { out.writeByte(126); out.writeShort(bytes.length); }
            else { out.writeByte(127); out.writeLong(bytes.length); }
            out.write(bytes);
            out.flush();
        }

        private void send(Map<String, Object> response) throws IOException {
            send(response, null);
        }

        private void send(Map<String, Object> response, String completedTask) throws IOException {
            byte[] bytes = stringifyJson(response).getBytes(UTF_8);
            if (!frameWithinLimit(bytes.length)) {
                bytes = stringifyJson(rpcError(response.get("id"), ERR_FRAME_TOO_LARGE, "frame exceeds 128KiB")).getBytes(UTF_8);
                if (!frameWithinLimit(bytes.length)) {
                    bytes = stringifyJson(rpcError(null, ERR_FRAME_TOO_LARGE, "frame exceeds 128KiB")).getBytes(UTF_8);
                }
                frame(1, bytes);
                closeFrame(1009);
                throw new IOException("response exceeds 128KiB");
            }
            if (completedTask != null) notifyClient("llm.done", mapOf("taskId", completedTask));
            frame(1, bytes);
        }

        @SuppressWarnings("unchecked")
        private void handle(String text) throws IOException {
            Map<String, Object> request;
            try {
                request = parseJsonObject(text);
            } catch (IllegalArgumentException e) {
                boolean nonObject = "expected json object".equals(e.getMessage());
                send(rpcError(null, nonObject ? ERR_INVALID_REQUEST : ERR_PARSE_ERROR, "invalid request"));
                return;
            }
            Object id = request.get("id"), raw = request.get("params");
            if (!(id == null || id instanceof String || id instanceof Number)
                || (id instanceof Double && !Double.isFinite((Double) id))) {
                send(rpcError(null, ERR_INVALID_REQUEST, "invalid id"));
                return;
            }
            if (!"2.0".equals(request.get("jsonrpc")) || !(request.get("method") instanceof String)) {
                send(rpcError(id, ERR_INVALID_REQUEST, "expected JSON-RPC 2.0 request"));
                return;
            }
            String method = (String) request.get("method");
            if (!authenticated && !"auth.exchange".equals(method) && !"sys.ping".equals(method)) {
                send(rpcError(id, ERR_UNAUTHORIZED, "auth.exchange required first"));
                return;
            }
            if (raw != null && !(raw instanceof Map)) {
                send(rpcError(id, ERR_INVALID_PARAMS, "params must be an object"));
                return;
            }
            Map<String, Object> params = raw == null ? mapOf() : (Map<String, Object>) raw;
            try {
                Map<String, Object> result;
                switch (method) {
                    case "sys.ping":
                        result = mapOf("pong", true);
                        break;
                    case "auth.exchange":
                        String token = authenticated ? null : exchange(params.get("pairToken"));
                        if (token == null) {
                            send(rpcError(id, ERR_PAIRING_INVALID, "pairToken invalid or already used"));
                            return;
                        }
                        authenticated = true;
                        result = mapOf("sessionToken", token, "protocolVersion", PROTOCOL_VERSION);
                        break;
                    case "sys.capabilities":
                        result = mapOf("protocolVersion", PROTOCOL_VERSION, "transport", "wss",
                                "maxFrameBytes", MAX_FRAME_BYTES, "namespaces", Arrays.asList(NAMESPACES),
                                "liveMethods", bridge.liveMethods(), "reuseMethods", bridge.reuseMethods(),
                                "skeleton", bridge.liveMethods().isEmpty());
                        break;
                    case "llm.chat.stream":
                        Object task = params.get("taskId");
                        String taskId = task instanceof String && !task.equals("") ? (String) task : "llm-" + UUID.randomUUID();
                        params.put("taskId", taskId);
                        result = bridge.route(method, params, delta -> {
                            try {
                                notifyClient("llm.delta", mapOf("taskId", taskId, "delta", delta));
                            } catch (IOException e) { throw new WriteFailure(e); }
                        });
                        result.put("taskId", taskId);
                        send(rpcResult(id, result), taskId);
                        return;
                    default:
                        result = bridge.route(method, params, null);
                }
                if (result == null) throw new IllegalStateException("empty port result");
                send(rpcResult(id, result));
            } catch (LocalWssBridge.BridgeError e) {
                Map<String, Object> response = rpcError(id, e.code, e.getMessage());
                String source = bridge.reuseSource(method);
                if (e.code == ERR_NOT_IMPLEMENTED && source != null) {
                    ((Map<String, Object>) response.get("error")).put("data", mapOf("reuse", source));
                }
                send(response);
                if (e.code == ERR_FRAME_TOO_LARGE) {
                    closeFrame(1009);
                    throw new IOException("stream exceeds 128KiB");
                }
            } catch (WriteFailure e) {
                throw (IOException) e.getCause();
            } catch (RuntimeException e) {
                send(rpcError(id, ERR_INTERNAL_ERROR, "handler error"));
            }
        }

        private void notifyClient(String method, Map<String, Object> params) throws IOException {
            send(mapOf("jsonrpc", "2.0", "method", method, "params", params));
        }
    }
}
