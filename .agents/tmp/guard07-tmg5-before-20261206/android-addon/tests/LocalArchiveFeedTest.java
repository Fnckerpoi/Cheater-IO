package com.turboio.addon;

import java.io.DataInputStream;
import java.io.IOException;
import java.net.HttpURLConnection;
import java.net.Proxy;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.util.Arrays;
import java.util.Objects;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;

public final class LocalArchiveFeedTest {
    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private static void response(URI uri, String range, int expectedStatus, String contentRange, byte[] expected)
            throws IOException {
        HttpURLConnection http = (HttpURLConnection) uri.toURL().openConnection(Proxy.NO_PROXY);
        try {
            http.setConnectTimeout(3000);
            http.setReadTimeout(10000);
            http.setInstanceFollowRedirects(false);
            if (range != null) http.setRequestProperty("Range", range);
            int status = http.getResponseCode();
            check(status == expectedStatus, "Expected HTTP " + expectedStatus + ", received " + status);
            check(Objects.equals(contentRange, http.getHeaderField("Content-Range")), "Incorrect Content-Range");
            check(http.getContentLength() == expected.length, "Incorrect Content-Length");
            if (status >= 400) return;
            check("application/zip".equals(http.getContentType()), "Incorrect ZIP media type");
            try (DataInputStream input = new DataInputStream(http.getInputStream())) {
                byte[] received = new byte[expected.length];
                input.readFully(received);
                check(Arrays.equals(received, expected) && input.read() == -1, "ZIP bytes differ");
            }
        } finally {
            http.disconnect();
        }
    }

    private static void missing(URI uri) throws IOException {
        response(uri, null, 404, null, new byte[0]);
    }

    private static void rejectArchive(OfficialOtaFeed feed, byte[] zip) {
        try {
            feed.arm(zip);
        } catch (IOException expected) {
            return;
        }
        throw new AssertionError("Opened a download window for a rejected archive");
    }

    private static URI checkDownloads(OfficialOtaFeed feed, int port, byte[] zip, String queryVersion) throws IOException {
        byte[] callerCopy = zip.clone();
        feed.arm(callerCopy);
        callerCopy[0] ^= 1;
        URI uri = URI.create(feed.archiveUrl());
        check("http".equals(uri.getScheme()) && "127.0.0.1".equals(uri.getHost()) && uri.getPort() == port,
                "Expected the feed's loopback listener");
        check(!feed.status().contains(uri.getRawPath()), "Download address in status");
        response(uri, null, 200, null, zip);
        response(uri, "bytes=100-200", 206, "bytes 100-200/" + zip.length, Arrays.copyOfRange(zip, 100, 201));
        response(uri, "bytes=" + zip.length + "-", 416, null, new byte[0]);
        String query = "?packageType=firmware&packageName=strix+OS&glassesType=S3&deviceType=android&versionCode="
                + queryVersion;
        for (String path : OfficialOtaFeed.PATHS) missing(uri.resolve(path + query));
        missing(URI.create(uri + "?other=1"));
        return uri;
    }

    public static void main(String[] args) throws Exception {
        if (args.length != 2) throw new IllegalArgumentException("Expected CROWN2-R2 and TMG5 ZIP paths");
        byte[] r2 = Files.readAllBytes(Paths.get(args[0]));
        byte[] tmg5 = Files.readAllBytes(Paths.get(args[1]));
        AtomicLong clock = new AtomicLong(1000);
        AtomicBoolean guard = new AtomicBoolean(true);
        OtaProfile candidate = OtaProfile.CROWN2_R2_10715;
        OfficialOtaFeed local = OfficialOtaFeed.localArchive(clock::get, guard::get, candidate);
        try (OfficialOtaFeed feed = local) {
            check(feed.archiveUrl().isEmpty(), "Address available before start");
            int port = feed.start(0);
            rejectArchive(feed, tmg5);
            check(feed.archiveUrl().isEmpty(), "Wrong candidate opened a window");
            URI first = checkDownloads(feed, port, r2, "01.00.07.0015");
            clock.addAndGet(899999L);
            response(first, "bytes=0-0", 206, "bytes 0-0/" + r2.length, Arrays.copyOf(r2, 1));
            clock.incrementAndGet();
            missing(first);
            check(feed.archiveUrl().isEmpty(), "Expired window still returned an address");

            feed.arm(r2);
            URI next = URI.create(feed.archiveUrl());
            missing(first);
            guard.set(false);
            missing(next);
            rejectArchive(feed, r2);
            guard.set(true);
            check(feed.archiveUrl().isEmpty(), "Guard recovery revived an old window");

            feed.arm(r2);
            URI beforeFailure = URI.create(feed.archiveUrl());
            byte[] changed = r2.clone();
            changed[changed.length - 1] ^= 1;
            rejectArchive(feed, changed);
            missing(beforeFailure);
            check(feed.archiveUrl().isEmpty(), "Failed verification left an address available");
        }
        check(local.archiveUrl().isEmpty(), "Closed feed returned an address");
        rejectArchive(local, r2);

        try (OfficialOtaFeed feed = OfficialOtaFeed.localArchive(clock::get, guard::get, OtaProfile.TMG5_10611)) {
            URI uri = checkDownloads(feed, feed.start(0), tmg5, "01.00.06.0011");
            feed.disarm();
            missing(uri);
            check(feed.archiveUrl().isEmpty(), "Explicit revocation left an address available");
        }
        try (OfficialOtaFeed legacy = new OfficialOtaFeed(clock::get, guard::get, true, candidate)) {
            legacy.start(0);
            rejectArchive(legacy, r2);
        }
        try {
            OfficialOtaFeed.localArchive(clock::get, guard::get, OtaProfile.STOCK10611);
            throw new AssertionError("Stock control selected as an experimental archive");
        } catch (IllegalArgumentException expected) {
            // The stock control is outside the experimental archive registry.
        }
        System.out.println("CROWN2-R2 and TMG5 verified loopback ZIP downloads, ranges and revocation passed");
    }
}
