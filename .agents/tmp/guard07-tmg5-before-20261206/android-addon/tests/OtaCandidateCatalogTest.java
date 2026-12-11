package com.turboio.addon;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.DirectoryStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

public final class OtaCandidateCatalogTest {
    // Historical token, pinned ZIP SHA-256 and canonical private file name.
    private static final String[][] ARCHIVES = {
        {"TurboPhoto-R3", "658352deed03c27102ad4151b104389d7f19a7690c505486d188261a483a32ff", "StrixOS-1.0.4.12-TurboPhoto-menu8-EXPERIMENTAL-UNFLASHED.zip"},
        {"TNV1", "e2a76fdcf0d3d07d766a7329d2d93b32350cb8309b73fc9c73726498fafddecb", "StrixOS-1.0.4.12-TurboNavigation-TNV1-EXPERIMENTAL.zip"},
        {"ANIM60", "46d7fd38fdfcb37804b9d8d549f6e224cbfd7dcf149f9855b5ab8afb4d25e579", "StrixOS-1.0.4.12-TurboAnimation-ANIM60-CANDIDATE-NOT-APPROVED.zip"},
        {"TMU1-session-fix", "307a0d41aa76b3ed91a8fcc07b09329d76d78a51584c9954c7896d64b1ad9a81", "StrixOS-1.0.4.12-TurboMusic-TMU1-EXPERIMENTAL.zip"},
        {"TWR1-WEB03-AP", "a7a1e98dd22bd45a87bba5f8c19862d5fa3a5f0d5877ed4330cca8face75575c", "StrixOS-1.0.4.12-TurboWeRead-TWR1-EXPERIMENTAL.zip"},
        {"TFP1-FOCUS04", "ad5054e3d7bda90e94d293bea882bd8dd5a125bcc8f42c13a59b2e149313c9e3", "StrixOS-1.0.4.12-TurboFocus-TFP1-FOCUS04-EXPERIMENTAL.zip"},
        {"TGR1-GLOBAL-01", "79e56482f4b3688d527ac2ef9c43d7157e6e0767a2d9625aeefe58033808c2ac", "StrixOS-1.0.4.12-TurboGlobalRemote-TGR1-CANDIDATE-NOT-APPROVED.zip"},
        {"TLC1-01", "5e2b85acb9cd25e0b245838e665e39d291eae4aae640308f126718eb3185e519", "StrixOS-1.0.4.12-TurboLifeLogCoexist-TLC1-CANDIDATE-NOT-APPROVED.zip"},
        {"TMIG1", "f1d3616cfde5d128a9b60baab420559e38d19300838b0b87ceb1010f2ac5c940", "StrixOS-1.0.5.5-TurboIO-TMIG1-CANDIDATE-NOT-APPROVED.zip"},
        {"TVP2", "154f0f8e68a69b8fb93f869e423081ee43969bf09c5174e8dbeac192c1047c11", "StrixOS-1.0.5.5-TurboIO-TVP2-CANDIDATE-NOT-APPROVED.zip"},
        {"TMG2-CANDIDATE-NOT-APPROVED", "6ae710233feec65e23816f4c89e75584de5f1abdde1f0aa8d74c4a3535ca8473", "StrixOS-1.0.5.5-TurboIO-TMG2-CANDIDATE-NOT-APPROVED.zip"},
        {"TAP1-TEST-01", "5ef21d8c18501d03fad6edee4fe039649cb567352e30dbd234081ecf97140afa", "TurboIO-TAP1-TEST-01.zip"},
        {"TMIG2-VIDEO-R1", "c03321061605aba186b44e7b90d86d3b13a2f75e081687fc684680e2800a4e8a", "TMIG2-VIDEO-R1-1.0.6.11-lab.zip"},
        {"TMG3-REPAIRED-127-01", "adf7a6fa6531c6246e0a067343310ac4c662ddd5b76fbe3aba457a8c4ac68c87", "Strix-OS-1.0.5.12-TMG3.zip"},
        {"TMG3-1.0.6.11", "c451dce891907de6efbde767f0ab351fd7703f3dff35e76bf0d049d78a643732", "StrixOS-1.0.6.11-TurboIO-TMG3-OFFLINE-CANDIDATE.zip"},
        {"TMG4-10611-7af9f2c9", "7af9f2c98b183bf5d3d6b1f9eb12b80b696de35f241e348929efd2dc0c8fe536", "TMG4-10611-7af9f2c9.zip"},
        {"TMG4-10611", "554c897a995ed4dafd9d2d8ae11317398de8c927f618897fa1aa9a1b8a47f26e", "StrixOS-1.0.6.11-TurboIO-TMG4-OFFLINE-CANDIDATE.zip"},
        {"TMG4.1-10611", "b4110febf1ad290e400abf4c7a431244a8856dbc59d4b089000bd46380749cab", "StrixOS-1.0.6.11-TurboIO-TMG4.1-10611-OFFLINE-CANDIDATE.zip"},
        {"TMG4.3-10611", "e6dc87a6f948154a8276e1727f154752b3cf6c9120ee945a4bf1963bfb25d708", "StrixOS-1.0.6.11-TurboIO-TMG4.3-10611-OFFLINE-CANDIDATE.zip"},
        {"TMG5-10611", "805ce6238e883c5af3d05b97e5e2e7cd3d7d472ee638534dbbf9e346c3d42269", "TMG5-10611.zip"},
        {"T10715-CROWN2", "30b3d061a165f9c5c2179c01638cc89e003c05b177fcc5b27d8ae9afad1a6684", "T10715-CROWN2-public-ip-ececwxwv-lab.zip"},
        {"T10715-CROWN2-MENU-FINAL", "abb200c069dddd67ed1871c1aa46f7eb2c88624871da654bc2d98c0e3d3f2ad3", "T10715-CROWN2-MENU-FINAL.zip"},
        {"T10715-CROWN2-R2", "b216adba37644a7ee952a3ffea412781a4557cafe872d665c74bd970465e5d88", "T10715-CROWN2-R2-1.0.7.15-lab.zip"},
        {"TMG3-CANDIDATE-NOT-APPROVED", "2e5eff12002191523c35d708f83dbb42422d724e5abd390f74a9416c3788cb93", "StrixOS-1.0.5.12-TurboIO-TMG3-CANDIDATE.zip"}
    };
    private static final Set<String> STOCK_DIGESTS = new HashSet<>(Arrays.asList(
            "54eb155b1b9980c0334005c2051720879204b6b5448180ee594eb735b92e905a",
            "22c1d844a7b30715f7f2406032042a2caa74a4442e2bd9437c1ac67a6e3990a3",
            "2927917f976ef3c9b183253e2342a7a0c85a3e454e973876100f3158da5ec367",
            "b7bfd3cc73528e3e9995ad227dc877c8334d43dc8051436e2d2ccff2ca0b4133",
            "e403d73b84c20277f183788d778beb7a0ad8336af27efb112c66b7169fcaa320",
            "6f5ca527bafa43d0322bc32fe9263c1c0374dec0c974fb2a153146a134c6dab0"));
    private static final List<OtaProfile> DEVICE_AUTHORIZED = Arrays.asList(
            OtaProfile.TAP1, OtaProfile.TVP2, OtaProfile.TMIG1, OtaProfile.TMG4_10611, OtaProfile.TMG4_1_10611,
            OtaProfile.TMG4_3_10611, OtaProfile.TMG5_10611, OtaProfile.CROWN2_10715, OtaProfile.CROWN2_R2_10715);

    public static void main(String[] args) throws Exception {
        Map<String, OtaProfile> byDigest = checkCatalog();
        Set<OtaProfile> imported = new LinkedHashSet<>();
        Set<String> controls = new HashSet<>();
        Path saved = Files.createTempDirectory("ota-catalog-");
        try {
            List<String> paths = new ArrayList<>();
            for (String arg : args) {
                if (arg.startsWith("@")) paths.addAll(Files.readAllLines(Paths.get(arg.substring(1)), StandardCharsets.UTF_8));
                else paths.add(arg);
            }
            for (String input : paths) {
                Path path = Paths.get(input);
                if (Files.isDirectory(path)) {
                    try (DirectoryStream<Path> files = Files.newDirectoryStream(path, "*.zip")) {
                        for (Path zip : files) checkArchive(zip, byDigest, saved, imported, controls);
                    }
                } else {
                    checkArchive(path, byDigest, saved, imported, controls);
                }
            }
            if (!imported.isEmpty()) {
                Set<String> expectedNames = new HashSet<>();
                Set<String> expectedTokens = new HashSet<>();
                for (OtaProfile p : imported) {
                    expectedNames.add(p.archiveFileName());
                    expectedTokens.add(p.token);
                }
                check(expectedNames.equals(fileNames(saved)), "Saved files differ from the verified inputs");
                check(expectedTokens.equals(new HashSet<>(Arrays.asList(Crown2Release.verifySaved(saved).split("、")))),
                        "Saved catalog differs from the verified inputs");
            } else {
                rejected(() -> Crown2Release.verifySaved(saved), "Unexpected archive in empty directory");
            }
        } finally {
            deleteDirectory(saved);
        }
        Set<String> missing = new LinkedHashSet<>();
        for (OtaProfile profile : byDigest.values()) if (!imported.contains(profile)) missing.add(profile.token);
        System.out.println("Catalog " + byDigest.size() + "; verified originals " + imported.size()
                + "; stock controls rejected " + controls.size() + "; without fixture " + String.join(", ", missing));
    }

    private static Map<String, OtaProfile> checkCatalog() {
        OtaProfile[] catalog = OtaProfile.localArchiveCandidates();
        Map<String, OtaProfile> byDigest = new LinkedHashMap<>();
        Set<String> tokens = new HashSet<>();
        Set<String> names = new HashSet<>();
        for (String[] row : ARCHIVES) {
            String token = row[0], sha = row[1], name = row[2];
            OtaProfile p = OtaProfile.fromJournal(sha, token);
            check(p != null && p.hasLocalArchive() && Arrays.asList(catalog).contains(p), "Missing pinned candidate " + token);
            check(name.equals(Crown2Release.fileName(p)), "Wrong private filename for " + token);
            check(p.supportsDeviceAuthorization() == DEVICE_AUTHORIZED.contains(p), "Unexpected device authorization " + token);
            check(p.acceptsSource(p.version) == p.supportsDeviceAuthorization(), "Wrong readback policy " + token);
            if (!DEVICE_AUTHORIZED.contains(p) || p == OtaProfile.CROWN2_R2_10715) {
                check(!p.hasOfficialVersions() && p.queryVersionCode() == 0 && p.queryVersionName() == null
                        && !p.acceptsQuery("01.00.07.0015"), "Local archive extends official discovery " + token);
            }
        }
        String crown2PublishedName = "T10715-CROWN2-1.0.7.15-lab.zip";
        for (OtaProfile p : catalog) {
            check(byDigest.put(p.sha, p) == null && tokens.add(p.token) && names.add(p.archiveFileName()),
                    "Duplicate identity or file " + p.token);
            check(OtaProfile.fromJournal(p.sha, p.token) == p, "Candidate missing from journal lookup " + p.token);
            check(OtaProfile.fromJournal(p.sha, "") == null && OtaProfile.fromJournal("", p.token) == null,
                    "Incomplete journal " + p.token);
            check(!p.acceptsSource("unmeasured version"), "Unknown device version accepted for " + p.token);
            checkPins(p);
            if (p == OtaProfile.TMG4_EARLY_10611) {
                check(OtaProfile.TMG4_10611.archiveFileName().equals(p.archiveAlias()), "Missing TMG4 shared name");
            } else if (p == OtaProfile.CROWN2_10715 || p == OtaProfile.CROWN2_MENU_10715) {
                check(crown2PublishedName.equals(p.archiveAlias()), "Missing published CROWN2 name for " + p.token);
            }
            check(!p.archiveFileName().equals(p.archiveAlias()), "Shared filename used for private storage " + p.token);
        }
        check("Strix_OS_1.0.5.5".equals(OtaProfile.TMG2.directory)
                && OtaProfile.TMG2.directory.equals(OtaProfile.TMIG1.directory), "Wrong historical 10505 preparation path");
        check("Strix_OS_1.0.5.12".equals(OtaProfile.TMG3_10512.directory)
                && OtaProfile.TMG3_10512.directory.equals(OtaProfile.TMG3_REPAIRED_10512.directory),
                "Wrong historical 10512 preparation path");
        OtaProfile first = catalog[0];
        catalog[0] = null;
        check(OtaProfile.localArchiveCandidates()[0] == first, "Mutable catalog");
        for (OtaProfile p : byDigest.values()) {
            for (OtaProfile other : byDigest.values()) {
                if (p != other) check(OtaProfile.fromJournal(p.sha, other.token) == null, "Mixed journal " + other.token);
            }
        }
        check(!OtaProfile.STOCK10611.hasLocalArchive() && !OtaProfile.STOCK10611.supportsDeviceAuthorization(), "Stock is selectable");
        for (String sha : STOCK_DIGESTS) check(!byDigest.containsKey(sha), "Stock in experiment catalog");
        return byDigest;
    }

    private static void checkPins(OtaProfile p) {
        String[] pins = p.pins();
        Set<String> names = new HashSet<>();
        int apBytes = 0;
        for (String pin : pins) {
            String[] fields = pin.split(" ");
            check(fields.length == 3 && fields[2].matches("[a-f0-9]{64}") && names.add(fields[0]), "Invalid pin " + p.token);
            int length = Integer.parseInt(fields[1]);
            check(length > 0, "Invalid member size " + p.token);
            if (fields[0].equals("nuttx_ap.bin")) apBytes = length;
        }
        check(names.contains("OtaFileInfo.json") && apBytes == p.apSize, "Incomplete pins " + p.token);
        String first = pins[0];
        pins[0] = null;
        check(first.equals(p.pins()[0]), "Mutable member pins " + p.token);
    }

    private static void checkArchive(Path path, Map<String, OtaProfile> byDigest, Path saved, Set<OtaProfile> imported,
                                     Set<String> controls) throws Exception {
        byte[] bytes = Files.readAllBytes(path);
        String digest = OtaPackage.hash("SHA-256", bytes);
        if (STOCK_DIGESTS.contains(digest)) {
            rejected(() -> Crown2Release.saveVerified(bytes, saved), "Imported stock " + path);
            rejected(() -> Crown2Release.saveVerified(bytes, saved, OtaProfile.STOCK10611), "Imported explicit stock " + path);
            controls.add(digest);
            return;
        }
        OtaProfile p = byDigest.get(digest);
        check(p != null, "Unrecognized input ZIP " + path + " (" + digest + ")");
        check(Crown2Release.saveVerified(new ByteArrayInputStream(bytes), saved) == p, "Wrong candidate for " + path);
        check(Arrays.equals(bytes, Files.readAllBytes(saved.resolve(p.archiveFileName()))), "Changed saved ZIP " + p.token);
        OtaProfile sameBase = null, otherBase = null;
        for (OtaProfile peer : byDigest.values()) {
            if (peer == p) continue;
            if (!p.version.equals(peer.version)) otherBase = peer;
            else if (sameBase == null || peer.zipSize == p.zipSize) sameBase = peer;
        }
        if (sameBase != null) checkDifferentProfile(bytes, saved, sameBase);
        check(otherBase != null, "Missing cross-base comparison profile for " + p.token);
        checkDifferentProfile(bytes, saved, otherBase);
        checkDirectory(bytes, p, sameBase, otherBase);
        bytes[bytes.length - 1] ^= 1;
        rejected(() -> Crown2Release.saveVerified(bytes, saved), "Imported altered same-length ZIP " + p.token);
        Crown2Release.verifySaved(saved, p);
        imported.add(p);
    }

    private static void checkDifferentProfile(byte[] bytes, Path saved, OtaProfile peer) throws IOException {
        rejected(() -> Crown2Release.saveVerified(bytes, saved, peer), "Imported as " + peer.token);
    }

    private static void checkDirectory(byte[] verified, OtaProfile p, OtaProfile sameBase, OtaProfile otherBase) throws IOException {
        Path root = Files.createTempDirectory("ota-members-");
        Path relative = Paths.get("files", "ota", p.directory);
        Path directory = Files.createDirectories(root.resolve(relative));
        try {
            try (ZipInputStream zip = new ZipInputStream(new ByteArrayInputStream(verified))) {
                for (ZipEntry entry; (entry = zip.getNextEntry()) != null; ) {
                    Files.copy(zip, directory.resolve(entry.getName()));
                }
            }
            check(OtaPackage.freezePreparedDirectory(root, relative, p).profile == p, "Rejected prepared directory for " + p.token);
            if (sameBase != null) {
                rejected(() -> OtaPackage.freezePreparedDirectory(root, relative, sameBase), "Same-base directory verified as " + sameBase.token);
            }
            rejected(() -> OtaPackage.freezePreparedDirectory(root, relative, otherBase), "Different-base directory verified as " + otherBase.token);
        } finally {
            deleteDirectory(directory);
            Files.delete(root.resolve("files/ota"));
            Files.delete(root.resolve("files"));
            Files.delete(root);
        }
    }

    private static Set<String> fileNames(Path directory) throws IOException {
        Set<String> names = new HashSet<>();
        try (DirectoryStream<Path> files = Files.newDirectoryStream(directory)) {
            for (Path file : files) names.add(file.getFileName().toString());
        }
        return names;
    }

    private static void deleteDirectory(Path directory) throws IOException {
        try (DirectoryStream<Path> files = Files.newDirectoryStream(directory)) {
            for (Path file : files) Files.delete(file);
        }
        Files.delete(directory);
    }

    private interface IoCheck { void run() throws IOException; }

    private static void rejected(IoCheck operation, String message) throws IOException {
        try {
            operation.run();
        } catch (IOException expected) {
            return;
        }
        throw new AssertionError(message);
    }

    private static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }
}
