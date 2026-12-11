package com.turboio.addon;

import android.app.*;
import android.content.*;
import android.os.Environment;
import android.os.Handler;
import com.rayneo.venus.MainActivity;
import java.io.*;
import java.lang.reflect.Field;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;
import java.util.zip.ZipFile;

/** Exercises foreground controls, real archive storage and loopback HTTP with a simulated 523 host. */
public final class OfficialOtaLocalGuardTest {
    private static final String CHOOSE = "选择实验固件", GRANT = "一键核验并授权升级";
    private static final String PREPARE = "仅准备本机下载（15 分钟）", REVOKE = "关闭下载并撤销未使用授权";
    private static final String VERIFY = "核验本机 ZIP 和原厂目录", ADDRESS = "查看本机下载地址";
    private static final String INSPECT = "只读预检（含眼镜状态）", READBACK = "已自然回首页：允许只读回查";
    private static final String RELEASE = "已检查结果对应的菜单与功能：解除结果保护";
    private static final OtaProfile TMG5 = OtaProfile.TMG5_10611, CROWN2 = OtaProfile.CROWN2_10715, R2 = OtaProfile.CROWN2_R2_10715;
    private static final String OS_10611 = TMG5.version, OS_10715 = CROWN2.version;
    private static final MainActivity host = new MainActivity();
    private static final Application app = ActivityThread.currentApplication();
    private static final Map<OtaProfile, Path> archives = new HashMap<>();

    private static void require(boolean condition, String reason) {
        if (!condition) throw new AssertionError(reason + "\n" + OfficialOtaBridge.status());
    }
    private static void shows(String... text) {
        String status = OfficialOtaBridge.status();
        for (String expected : text) require(status.contains(expected), "Missing status: " + expected);
    }
    private static void locked() { shows("授权：0", "阶段：LOCKED"); }
    private static boolean screenShows(String text) {
        return EditorialUI.visibleBody.children.stream().anyMatch(view -> view.getText().toString().contains(text));
    }
    private static void click(String label) {
        Runnable action = EditorialUI.buttons.get(label);
        require(action != null, "Missing control: " + label + " in " + EditorialUI.buttons.keySet());
        action.run();
    }
    private static void acceptConfirmation() {
        Runnable ok = EditorialUI.confirmation;
        require(ok != null, "Missing confirmation dialog");
        EditorialUI.confirmation = null;
        ok.run();
    }
    private static void confirmedClick(String label) { click(label); acceptConfirmation(); }
    private static void open() throws InterruptedException {
        require(OfficialOtaBridge.enabled(), "Guard unavailable before init");
        OfficialOtaBridge.init(app);
        app.callbacks.onActivityResumed(host);
        OfficialOtaBridge.show(host);
        Handler.advance(0);
    }
    private static void choose(OtaProfile profile) {
        click(CHOOSE);
        int index = Arrays.asList(AlertDialog.choices).indexOf(profile.name);
        require(index >= 0, "Picker omits " + profile.token);
        AlertDialog.select(index);
        shows("候选：" + profile.name + "\n");
    }
    private static void awaitMain(BooleanSupplier condition, String reason) throws InterruptedException {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(20);
        while (!condition.getAsBoolean()) {
            long remaining = deadline - System.nanoTime();
            require(remaining > 0, reason);
            Handler.runNext(Math.max(1, TimeUnit.NANOSECONDS.toMillis(remaining)));
        }
    }
    private static void queries(int offset, Integer... expected) {
        List<Integer> actual = new ArrayList<>();
        for (NavReflect.Message m : NavReflect.sent.subList(offset, NavReflect.sent.size())) {
            require(OtaFrame.readOnly(m.e) && NativeTransfer.current.equals(m.b), "Unexpected outbound frame or peer");
            actual.add(OtaFrame.decode(m.e).type);
        }
        require(actual.equals(Arrays.asList(expected)), "Expected queries " + Arrays.toString(expected) + ", got " + actual);
    }
    private static void awaitQueries(int offset) throws InterruptedException {
        awaitMain(() -> NavReflect.sent.size() > offset, "No preflight queries from foreground action");
        queries(offset, 1, 2, 11);
    }
    private static void reply(String peer, int type, Object payload) {
        Map<String,Object> message = OtaFrame.object("businessId", "MARS_FOTA", "deviceId", peer,
                "payload", OtaFrame.encode(type, payload, null));
        OfficialOtaBridge.observe("messageReceived", OtaFrame.object("message", message));
    }
    private static void version(String os) {
        reply(NativeTransfer.current, 1, OtaFrame.object("OsVersion", os, "OtaValidationState", "idle",
                "OtaValidationConfirmed", true, "PackageTypes", Collections.singletonList("files")));
    }
    private static void battery() { reply(NativeTransfer.current, 2, OtaFrame.object("BatteryLevel", 78)); }
    private static void idle(String peer) { reply(peer, 11, OtaFrame.object("Result", true)); }
    private static void preflight(String os) throws InterruptedException {
        int offset = NavReflect.sent.size();
        click(INSPECT);
        awaitQueries(offset);
        version(os); battery(); idle(NativeTransfer.current);
        shows("版本=true", "电量=true", "空闲=true");
        locked();
    }
    private static void saveArchive(OtaProfile profile) throws IOException {
        Path directory = Files.createDirectories(app.getExternalFilesDir("firmware").toPath());
        Crown2Release.saveVerified(Files.readAllBytes(archives.get(profile)), directory, profile);
    }
    private static Path prepareDirectory(OtaProfile profile, Path archive) throws IOException {
        Path dir = Files.createDirectories(Context.root().resolve("files/ota").resolve(profile.directory));
        try (ZipFile zip = new ZipFile(archive.toFile())) {
            for (String pin : profile.pins()) {
                String name = pin.substring(0, pin.indexOf(' '));
                try (InputStream input = zip.getInputStream(zip.getEntry(name))) {
                    Files.copy(input, dir.resolve(name), StandardCopyOption.REPLACE_EXISTING);
                }
            }
        }
        return dir;
    }

    private static String archiveUrl() {
        try {
            Field field = OfficialOtaBridge.class.getDeclaredField("feed");
            field.setAccessible(true);
            OfficialOtaFeed source = (OfficialOtaFeed) field.get(null);
            if (source == null) return "";
            return (String) OfficialOtaFeed.class.getDeclaredMethod("archiveUrl").invoke(source);
        } catch (ReflectiveOperationException e) {
            throw new AssertionError("Cannot read the local archive URL", e);
        }
    }
    private static HttpURLConnection localGet(String address) throws IOException {
        URI target = URI.create(address);
        require("http".equals(target.getScheme()) && "127.0.0.1".equals(target.getHost())
                && target.getPort() > 0 && target.getRawPath().startsWith("/p/"),
                "Expected an explicit loopback archive URL");
        HttpURLConnection http = (HttpURLConnection) target.toURL().openConnection(Proxy.NO_PROXY);
        http.setInstanceFollowRedirects(false);
        http.setConnectTimeout(3000);
        http.setReadTimeout(5000);
        return http;
    }
    private static Path downloadArchive(String address, OtaProfile candidate) throws IOException {
        require(!address.isEmpty(), "No local archive URL for " + candidate.token);
        Path received = Files.createTempFile(Context.root(), "download-", ".zip");
        HttpURLConnection http = localGet(address);
        try {
            require(http.getResponseCode() == HttpURLConnection.HTTP_OK, "Archive GET returned HTTP " + http.getResponseCode());
            try (InputStream in = http.getInputStream()) {
                Files.copy(in, received, StandardCopyOption.REPLACE_EXISTING);
            }
        } finally {
            http.disconnect();
        }
        require(Arrays.equals(Files.readAllBytes(archives.get(candidate)), Files.readAllBytes(received)),
                "GET returned different ZIP bytes for " + candidate.token);
        return received;
    }
    private static void awaitArchiveCheck() throws InterruptedException {
        awaitMain(() -> !OfficialOtaBridge.status().contains("本机 ZIP：正在核验"), "Archive inspection did not finish");
    }
    private static String prepareDownload() throws InterruptedException {
        click(PREPARE);
        require(EditorialUI.confirmation == null, "Download-only control asked for installation confirmation");
        awaitArchiveCheck();
        ClipboardManager clipboard = (ClipboardManager) host.getSystemService(Context.CLIPBOARD_SERVICE);
        int writes = clipboard.writes;
        click(ADDRESS);
        require(EditorialUI.confirmation != null, "No address dialog for the prepared download");
        String address = EditorialUI.confirmationText.split("\n", 2)[0];
        require(clipboard.writes == writes, "Opening the address dialog copied the URL without confirmation");
        acceptConfirmation();
        require(clipboard.writes == writes + 1 && address.contentEquals(clipboard.copiedText),
                "Confirming the address did not copy the displayed URL");
        return clipboard.copiedText.toString();
    }
    private static void assertWithdrawn(String address) throws IOException {
        HttpURLConnection http = localGet(address);
        try {
            int code = http.getResponseCode();
            require(code == HttpURLConnection.HTTP_NOT_FOUND || code == HttpURLConnection.HTTP_GONE,
                    "Withdrawn archive URL returned HTTP " + code);
        } catch (ConnectException stopped) {
            // Closing the previous candidate's listener also invalidates its URL.
        } finally {
            http.disconnect();
        }
    }
    private static void foregroundGrant(OtaProfile selected, String os) throws Exception {
        open();
        require(screenShows("预检有效期2分钟"), "Foreground preflight omitted its two-minute freshness window");
        if ("official-ota-r2-guard.txt".equals(System.getProperty("ota.test.marker"))) {
            shows("候选：" + R2.name + "\n");
        }
        choose(selected);
        saveArchive(selected);
        Path directory = Context.root().resolve("files/ota").resolve(selected.directory);
        require(Files.notExists(directory), "Test must start with no prepared directory");
        require(archiveUrl().isEmpty(), "Saving the archive published it before confirmation");
        click(GRANT);
        require(archiveUrl().isEmpty(), "Opening the confirmation published the archive");
        acceptConfirmation();
        awaitMain(() -> OfficialOtaBridge.status().contains("PREPARED_NOT_FOUND"), "Expected a missing prepared directory");
        Path received = downloadArchive(archiveUrl(), selected);
        locked(); queries(0);
        require(Context.serviceStarts == 0 && Files.notExists(directory), "Download alone began authorizing or prepared an install");
        prepareDirectory(selected, received);
        if (selected == CROWN2) preflight(os); // Previous valid replies for this same peer/candidate.
        int offset = NavReflect.sent.size();
        OtaProfile other = selected == R2 ? CROWN2 : R2;
        confirmedClick(GRANT);
        require(!OfficialOtaBridge.selectCandidate(other), "Switched candidate during local inspection");
        awaitQueries(offset);
        require(Context.serviceStarts == 1, "One-click action must start the foreground service exactly once");
        require(!OfficialOtaBridge.selectCandidate(other), "Switched candidate while awaiting replies");
        Handler.advance(250);
        locked();
        version(os); battery(); idle("other-device");
        Handler.advance(250);
        locked();
        idle(NativeTransfer.current);
        if (selected == R2) {
            OtaService.ready = false;
            Handler.advance(250);
            locked();
            OtaService.ready = true;
        }
        Handler.advance(250);
        awaitMain(() -> OfficialOtaBridge.status().contains("阶段：ARMED"), "Second directory check did not yield a grant");
        shows("候选：" + selected.name + "\n", "已核验 " + selected.token, "阶段：ARMED", "授权：1");
        require(!OfficialOtaBridge.selectCandidate(other), "Switched candidate with an unused grant");
        require(!prefs().getBoolean("pending", false), "Grant alone recorded an installation start");
        app.callbacks.onActivityPaused(host);
        locked();
        queries(offset, 1, 2, 11);
    }

    private static boolean officialQueue(int type, Object body, byte[] payload) {
        return Boolean.TRUE.equals(OfficialOtaBridge.allowQueue(new NavReflect.Message(
                OtaFrame.encode(type, body, payload), NativeTransfer.current, NavReflect.Biz.MARS_FOTA)));
    }

    private static void officialR2Flow() throws Exception {
        open(); choose(R2); saveArchive(R2);
        prepareDirectory(R2, downloadArchive(prepareDownload(), R2));
        confirmedClick(GRANT);
        awaitQueries(0);
        version(OS_10715); battery(); idle(NativeTransfer.current);
        Handler.advance(250);
        awaitMain(() -> OfficialOtaBridge.status().contains("阶段：ARMED"), "No grant for the prepared R2");
        queries(0, 1, 2, 11);
        require(!prefs().getBoolean("pending", false), "Grant started installation without the updater");
        require(officialQueue(3, OtaFrame.object("OtaSize", R2.zipSize), null), "Updater space query blocked");
        reply(NativeTransfer.current, 3, OtaFrame.object("Result", true));
        require(officialQueue(4, OtaFrame.object("Mode", 2), null), "Updater start blocked after the space reply");
        require(prefs().getBoolean("pending", false) && R2.token.equals(prefs().getString("profile", ""))
                && R2.sha.equals(prefs().getString("candidate", "")), "Start was not recorded for the selected candidate");
        shows("阶段：STARTING", "授权：0");
        OtaPackage original = OtaPackage.verify(Files.readAllBytes(archives.get(R2)), R2);
        reply(NativeTransfer.current, 4, OtaFrame.object("Result", true));
        reply(NativeTransfer.current, 5, OtaFrame.object());
        require(officialQueue(5, OtaFrame.object("OtaVersion", R2.version), null), "Updater version response blocked");
        reply(NativeTransfer.current, 6, OtaFrame.object("OtaVersion", R2.version));
        require(officialQueue(6, original.manifest(), null), "Updater manifest response blocked");
        for (int start = 0; start < R2.apSize; start += 51200) {
            int size = Math.min(51200, R2.apSize - start);
            Object requested = OtaFrame.object("Name", "nuttx_ap.bin", "Start", start, "Size", size);
            reply(NativeTransfer.current, 7, requested);
            require(officialQueue(7, requested, original.slice("nuttx_ap.bin", start, size)), "Updater AP response blocked");
        }
        reply(NativeTransfer.current, 9, OtaFrame.object());
        shows("阶段：INSTALLING", "AP 覆盖 " + R2.apSize + " / " + R2.apSize);
        Handler.advance(1000); // Let the bridge observe the connected peer for recovery.
        Handler.advance(OtaRecoveryGuard.MANUAL_QUIET_MS + 1);
        queriedReadback(OS_10715);
        require(prefs().getBoolean("pending", false), "A readback alone released the guard");
        confirmedClick(RELEASE);
        require(!prefs().getBoolean("pending", true), "Manual review and readback did not release the guard");
        locked();
    }

    private static void confirmationPeer() throws Exception {
        open(); choose(R2); saveArchive(R2); prepareDirectory(R2, archives.get(R2));
        click(GRANT); // A is paired when the dialog opens.
        NativeTransfer.current = "second-10715";
        acceptConfirmation();
        shows("重新确认");
        require(OfficialOtaBridge.selectCandidate(R2), "Confirmation for A started checking B");
        locked(); queries(0);
        require(Context.serviceStarts == 0, "Changed peer started the foreground service");

        click(GRANT); // B disappears while its own dialog is open.
        NativeTransfer.current = "";
        acceptConfirmation();
        shows("重新确认");
        require(archiveUrl().isEmpty(), "Changing peers published an unconfirmed archive");

        click(GRANT); // The dialog records that there is currently no connected device.
        NativeTransfer.current = "second-10715";
        acceptConfirmation();
        awaitArchiveCheck();
        Handler.advance(1000);
        locked(); queries(0);
        require(Context.serviceStarts == 0, "A disconnected confirmation authorized the peer that appeared in its dialog");

        NativeTransfer.current = "";
        confirmedClick(GRANT);
        awaitArchiveCheck();
        downloadArchive(archiveUrl(), R2);
        locked(); queries(0);
        NativeTransfer.current = "second-10715";
        Handler.advance(1000);
        version(OS_10715); battery(); idle(NativeTransfer.current);
        Handler.advance(250);
        locked(); queries(0);
        require(Context.serviceStarts == 0, "Reconnection reused the download-only confirmation");

        confirmedClick(GRANT);
        awaitQueries(0);
        version(OS_10715); battery(); idle(NativeTransfer.current);
        Handler.advance(250);
        awaitMain(() -> OfficialOtaBridge.status().contains("阶段：ARMED"), "Second directory check did not yield a grant");
        shows("阶段：ARMED", "授权：1");
        require(Context.serviceStarts == 1, "Fresh confirmation on B must request its own service");
        queries(0, 1, 2, 11);
    }

    private static void prepareOnly() throws Exception {
        open(); choose(R2); saveArchive(R2);
        String first = prepareDownload();
        Path received = downloadArchive(first, R2);
        locked(); queries(0);
        prepareDirectory(R2, received);
        click(REVOKE);
        require(archiveUrl().isEmpty(), "Revoke still advertised an archive");
        assertWithdrawn(first);

        // The correct directory, peer and read-only receipts are all available for this attempt.
        preflight(OS_10715);
        int offset = NavReflect.sent.size();
        String next = prepareDownload();
        assertWithdrawn(first);
        locked(); queries(offset);
        require(Context.serviceStarts == 0 && !prefs().getBoolean("pending", false), "Download-only control started an installation");
        app.callbacks.onActivityPaused(host);
        app.callbacks.onActivityStopped(host);
        Handler.advance(899999);
        downloadArchive(next, R2);
        Handler.advance(1);
        require(archiveUrl().isEmpty(), "Archive was advertised after its 15-minute window");
        assertWithdrawn(next);
        locked(); queries(offset);
    }
    private static void readOnlySource() throws Exception {
        open(); choose(CROWN2); saveArchive(CROWN2);
        prepareDirectory(CROWN2, archives.get(CROWN2));
        require(archiveUrl().isEmpty(), "Opening the guard published a source");
        click(VERIFY);
        awaitArchiveCheck();
        shows("本机 ZIP：已核验 " + CROWN2.token, "原厂安装目录：已核验 " + CROWN2.token);
        require(archiveUrl().isEmpty(), "Verifying local files published a source");
        click(ADDRESS);
        require(EditorialUI.confirmation == null, "Address dialog offered a ZIP after a read-only check");
        locked(); queries(0);
        preflight(OS_10715);
        require(archiveUrl().isEmpty() && Context.serviceStarts == 0, "Read-only device inspection published a source or started a service");
        queries(0, 1, 2, 11);
    }
    private static void wrongArchive() throws Exception {
        open(); choose(R2); saveArchive(R2);
        String original = prepareDownload();
        prepareDirectory(R2, downloadArchive(original, R2));
        Path target = app.getExternalFilesDir("firmware").toPath().resolve(R2.archiveFileName());
        Files.copy(archives.get(CROWN2), target, StandardCopyOption.REPLACE_EXISTING);
        click(PREPARE);
        awaitArchiveCheck();
        require(archiveUrl().isEmpty(), "Published CROWN2 as R2");
        assertWithdrawn(original);
        locked(); queries(0);

        saveArchive(R2);
        String beforeGrant = prepareDownload();
        byte[] damaged = Files.readAllBytes(archives.get(R2));
        damaged[damaged.length - 1] ^= 1;
        Files.write(target, damaged);
        Path download = Files.createDirectories(Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS).toPath()).resolve(R2.archiveFileName());
        Files.copy(archives.get(R2), download);
        downloadArchive(prepareDownload(), R2);
        Files.delete(download);
        confirmedClick(GRANT);
        awaitArchiveCheck();
        require(archiveUrl().isEmpty(), "Published a damaged ZIP with the correct R2 name and size");
        assertWithdrawn(beforeGrant);
        require(Context.serviceStarts == 0, "Invalid archive started the foreground service");
        locked(); queries(0);
    }
    private static void sharedArchiveName(OtaProfile alternate, OtaProfile release) throws Exception {
        open();
        String name = archives.get(alternate).getFileName().toString(); // Original public asset, before private storage renames it.
        Path saved = Files.createDirectories(app.getExternalFilesDir("firmware").toPath()).resolve(name);
        Path privateRelease = saved.resolveSibling(release.archiveFileName());
        if (release == CROWN2) require(!saved.equals(privateRelease), "Expected the original public CROWN2 asset name, distinct from private storage");
        Path download = Files.createDirectories(Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS).toPath()).resolve(name);
        for (OtaProfile selected : new OtaProfile[]{alternate, release}) {
            choose(selected);
            Path correct = archives.get(selected);
            Path other = archives.get(selected == alternate ? release : alternate);
            Files.deleteIfExists(saved);
            Files.deleteIfExists(privateRelease);
            Files.copy(correct, download, StandardCopyOption.REPLACE_EXISTING);
            downloadArchive(prepareDownload(), selected);
            click(REVOKE);

            Files.copy(other, saved);
            if (!saved.equals(privateRelease)) Files.copy(other, privateRelease);
            String address = prepareDownload();
            downloadArchive(address, selected);
            locked(); queries(0);

            Files.copy(other, download, StandardCopyOption.REPLACE_EXISTING);
            confirmedClick(GRANT);
            awaitArchiveCheck();
            require(archiveUrl().isEmpty(), "Published the other build as " + selected.token);
            assertWithdrawn(address);
            locked(); queries(0);

            byte[] damaged = Files.readAllBytes(correct);
            damaged[damaged.length - 1] ^= 1;
            Files.write(download, damaged);
            click(PREPARE);
            awaitArchiveCheck();
            require(archiveUrl().isEmpty(), "Published a same-length damaged archive as " + selected.token);
            locked(); queries(0);
            require(Context.serviceStarts == 0, "Preparing a shared-name archive started an installation service");
        }
    }
    private static void switchSameBase() throws Exception {
        open(); choose(CROWN2);
        saveArchive(CROWN2); saveArchive(R2);
        String previousUrl = prepareDownload();
        prepareDirectory(CROWN2, downloadArchive(previousUrl, CROWN2));
        preflight(OS_10715);
        click(GRANT);
        Runnable previousConfirmation = EditorialUI.confirmation;
        require(previousConfirmation != null, "Missing CROWN2 confirmation");
        choose(R2);
        require(archiveUrl().isEmpty(), "Switching candidates kept the previous archive advertised");
        assertWithdrawn(previousUrl);
        previousConfirmation.run();
        require(OfficialOtaBridge.selectCandidate(R2), "Old confirmation started a check for a different candidate");
        shows("本机 ZIP：尚未核验", "原厂安装目录：尚未核验", "版本=false", "电量=false", "空闲=false");
        int offset = NavReflect.sent.size();
        version(OS_10715); battery(); idle(NativeTransfer.current);
        shows("版本=false", "电量=false", "空闲=false");
        confirmedClick(GRANT); // R2 archive is valid, but the shared 10715 directory still holds CROWN2.
        awaitMain(() -> OfficialOtaBridge.status().contains("MEMBER_HASH_MISMATCH"), "CROWN2 preparation accepted for R2");
        locked(); queries(offset);
        require(Context.serviceStarts == 0, "Directory mismatch started authorization");

        Path dir = prepareDirectory(R2, downloadArchive(archiveUrl(), R2));
        assertWithdrawn(previousUrl);
        confirmedClick(GRANT);
        awaitQueries(offset);
        Path member = dir.resolve("smf.json");
        java.nio.file.attribute.FileTime modified = Files.getLastModifiedTime(member);
        byte[] changed = Files.readAllBytes(member);
        changed[0] ^= 1;
        Files.write(member, changed);
        Files.setLastModifiedTime(member, modified);
        version(OS_10715); battery(); idle(NativeTransfer.current);
        Handler.advance(250);
        awaitMain(() -> OfficialOtaBridge.status().contains("MEMBER_HASH_MISMATCH")
                || OfficialOtaBridge.status().contains("阶段：ARMED"), "No second directory check before the grant");
        shows("MEMBER_HASH_MISMATCH");
        locked(); queries(offset, 1, 2, 11);
    }

    private static SharedPreferences prefs() { return app.getSharedPreferences("turboio_official_ota_guard_v1", 0); }
    private static void restoreAndSeedPending() throws InterruptedException {
        open();
        shows("候选：" + TMG5.name + "\n", "结果记录：" + TMG5.name + "\n");
        locked();
        String peer = OtaPackage.hash("SHA-256", NativeTransfer.current.getBytes(StandardCharsets.UTF_8));
        require(prefs().edit().putBoolean("pending", true).putString("candidate", R2.sha).putString("profile", R2.token)
                .putString("peer", peer).putString("phase", "START_INTENT").commit(), "Could not seed historical journal");
    }
    private static void pending(boolean ordinaryBuild) throws InterruptedException {
        open();
        shows("结果记录：" + R2.name + "\n", "结果保护：待核对", "阶段：UNKNOWN", "授权：0");
        require(!OfficialOtaBridge.selectCandidate(CROWN2), "Pending history accepted a new selection");
        if (!ordinaryBuild) {
            confirmedClick(GRANT);
            queries(0);
            require(Context.serviceStarts == 0 && prefs().getBoolean("pending", false), "Pending history was reused for a grant");
            return;
        }
        require(!EditorialUI.buttons.containsKey(GRANT) && !EditorialUI.buttons.containsKey(CHOOSE), "Ordinary recovery exposed installation controls");
        Handler.advance(OtaRecoveryGuard.MANUAL_QUIET_MS + 1);
        queriedReadback(OS_10611); // The saved selection differs from the interrupted installation.
        confirmedClick(RELEASE);
        require(prefs().getBoolean("pending", false), "Wrong build released historical protection");
        queriedReadback(OS_10715);
        require(prefs().getBoolean("pending", false), "Readback alone released the R2 result guard");
        confirmedClick(RELEASE);
        require(!prefs().getBoolean("pending", true) && ("USER_INSPECTED_" + R2.token).equals(prefs().getString("phase", "")), "R2 recovery did not persist manual acceptance");
        require(!OfficialOtaBridge.enabled() && Context.serviceStarts == 0, "Ordinary build did not exit recovery-only mode");
        queries(0, 1, 11, 1, 11);
    }
    private static void legacyPending(String scenario) throws InterruptedException {
        OtaProfile historical = OtaProfile.TAP1;
        boolean recoverable = scenario.equals("legacy-tap1");
        String peer = OtaPackage.hash("SHA-256", NativeTransfer.current.getBytes(StandardCharsets.UTF_8));
        String sha = scenario.equals("legacy-unknown-sha") ? String.format("%064x", 1) : historical.sha;
        SharedPreferences.Editor old = prefs().edit().putBoolean("pending", true).putString("phase", "START_INTENT")
                .putString("peer", peer).putString("candidate", sha);
        if (scenario.equals("legacy-wrong-token")) old.putString("profile", CROWN2.token);
        require(old.commit(), "Could not seed historical START_INTENT");
        open();
        shows("结果保护：待核对", "授权：0");
        require(!EditorialUI.buttons.containsKey(GRANT), "Historical record exposed an installation grant");
        Handler.advance(OtaRecoveryGuard.MANUAL_QUIET_MS + 1);
        if (recoverable) {
            shows("结果记录：" + historical.name + "\n");
            queriedReadback(historical.version);
            Handler.advance(500); // Let the production dialog publish its next status update.
            require(screenShows("刷后启动及空闲回执有效（60 秒）"), "Fresh readback missing from the recovery screen");
            Handler.advance(60500); // Exactly 61 seconds since the last response.
            require(screenShows("请发起只读回查") && screenShows("回执须在 60 秒内") && !screenShows("回执有效（60 秒）"),
                    "Expired recovery screen did not request another readback");
            confirmedClick(RELEASE);
            require(prefs().getBoolean("pending", false), "61-second readback released the early TAP1 result guard");
            queries(0, 1, 11);
            queriedReadback(historical.version);
            require(prefs().getBoolean("pending", false), "Readback alone released the early TAP1 result guard");
            confirmedClick(RELEASE);
            require(!OfficialOtaBridge.enabled() && !prefs().getBoolean("pending", true), "Verified early TAP1 journal still pending");
            require(("USER_INSPECTED_" + historical.token).equals(prefs().getString("phase", "")), "Wrong legacy acceptance identity");
            queries(0, 1, 11, 1, 11);
        } else {
            shows("未知历史候选");
            confirmedClick(READBACK);
            version(historical.version); idle(NativeTransfer.current);
            confirmedClick(RELEASE);
            require(prefs().getBoolean("pending", false) && OfficialOtaBridge.enabled(), "Unrecognized historical identity was released");
            if (!NavReflect.sent.isEmpty()) queries(0, 1, 11);
        }
        require(Context.serviceStarts == 0, "Historical readback started the foreground installation service");
    }
    private static void queriedReadback(String os) {
        int offset = NavReflect.sent.size();
        confirmedClick(READBACK);
        queries(offset, 1, 11);
        version(os); idle(NativeTransfer.current);
    }

    public static void main(String[] args) throws Exception {
        archives.put(TMG5, Paths.get(args[1])); archives.put(CROWN2, Paths.get(args[2])); archives.put(R2, Paths.get(args[3]));
        switch (args[0]) {
            case "grant-10611": foregroundGrant(TMG5, OS_10611); break;
            case "grant-crown2": foregroundGrant(CROWN2, OS_10715); break;
            case "grant-r2": foregroundGrant(R2, OS_10715); break;
            case "official-r2": officialR2Flow(); break;
            case "switch-10715": switchSameBase(); break;
            case "prepare-only": prepareOnly(); break;
            case "read-only-source": readOnlySource(); break;
            case "wrong-archive": wrongArchive(); break;
            case "confirmation-peer": confirmationPeer(); break;
            case "shared-crown2":
                archives.put(OtaProfile.CROWN2_MENU_10715, Paths.get(args[4]));
                sharedArchiveName(OtaProfile.CROWN2_MENU_10715, CROWN2);
                break;
            case "shared-tmg4":
                archives.put(OtaProfile.TMG4_EARLY_10611, Paths.get(args[4]));
                archives.put(OtaProfile.TMG4_10611, Paths.get(args[5]));
                sharedArchiveName(OtaProfile.TMG4_EARLY_10611, OtaProfile.TMG4_10611);
                break;
            case "legacy-tap1": case "legacy-wrong-token": case "legacy-unknown-sha": legacyPending(args[0]); break;
            case "select": open(); choose(TMG5); break;
            case "restore": restoreAndSeedPending(); break;
            case "local-pending": pending(false); break;
            case "plain-pending": pending(true); break;
            case "plain":
                require(!OfficialOtaBridge.enabled(), "Ordinary build enabled guard without pending history");
                OfficialOtaBridge.init(app);
                require(app.callbacks == null && OfficialOtaBridge.allowQueue(new Object()) == null, "Ordinary build retained guard hooks");
                break;
            default: throw new IllegalArgumentException(args[0]);
        }
        String marker = System.getProperty("ota.test.marker", "");
        System.out.println("PASS " + args[0] + " (" + (marker.isEmpty() ? "ordinary build" : marker) + ")");
    }
}
