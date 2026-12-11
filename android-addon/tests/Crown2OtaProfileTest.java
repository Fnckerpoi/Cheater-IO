package com.turboio.addon;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Paths;

public final class Crown2OtaProfileTest {
    public static void main(String[] args) throws Exception {
        if (!"T10722-CROWN2-R2-MENU-GEOMETRY".equals(OtaProfile.forOfficialHost("1.0.36").token))
            throw new AssertionError("554 did not select the menu geometry candidate");
        byte[] archive = Files.readAllBytes(Paths.get(args[0]));
        String digest = OtaPackage.hash("SHA-256", archive);
        OtaProfile profile = OtaProfile.fromJournal(digest, "T10715-CROWN2");
        if (profile == null) throw new AssertionError("Published CROWN2 archive is unknown");
        OtaPackage verified = OtaPackage.verify(archive, profile);
        if (profile.pins().length != 20 || verified.size("nuttx_ap.bin") != 9397832)
            throw new AssertionError("Incomplete CROWN2 payload inventory");
        if (!profile.hasOfficialVersions() || !profile.acceptsSource("Strix OS 1.0.7.15")
                || profile.acceptsSource("Strix OS 1.0.6.11")
                || !profile.acceptsQuery("01.00.07.0015") || profile.acceptsQuery("01.00.06.0011")
                || !"0100070015".equals(profile.queryVersionName()) || profile.queryVersionCode() != 100070015)
            throw new AssertionError("CROWN2 OTA version mapping");
        if (!OtaProfile.TMG5_10611.acceptsQuery("01.00.06.0011")
                || OtaProfile.TMG5_10611.acceptsQuery("01.00.07.0015"))
            throw new AssertionError("10715 and 10611 query versions overlap");
        verifyFeed(archive, profile);
        if (OtaProfile.forOfficialHost("1.0.30") != profile)
            throw new AssertionError("523 did not select its CROWN2 profile");
        OtaProfile exProfile = OtaProfile.forOfficialHost("1.0.36");
        if (!"T10722-CROWN2-R2-MENU-GEOMETRY".equals(exProfile.token))
            throw new AssertionError("554 did not select the menu geometry candidate");
        if (OtaProfile.fromJournal(OtaProfile.CROWN2_R2_10722.sha, "T10722-CROWN2-R2") != OtaProfile.CROWN2_R2_10722)
            throw new AssertionError("Historical EX candidate no longer recoverable");
        if (!exProfile.acceptsSource("Strix OS 1.0.7.22") || exProfile.acceptsSource("Strix OS 1.0.7.15"))
            throw new AssertionError("EX CROWN2-R2 device source check failed");
        if (!exProfile.acceptsQuery("01.00.07.0022") || exProfile.acceptsQuery("01.00.07.0015") || exProfile.acceptsQuery("01.00.06.0011"))
            throw new AssertionError("EX CROWN2-R2 query version isolation failed");
        if (args.length >= 2) {
            byte[] exArchive = Files.readAllBytes(Paths.get(args[1]));
            OtaPackage.verify(exArchive, exProfile);
            try (OfficialOtaFeed exFeed = new OfficialOtaFeed(() -> 1000L, () -> true, true, exProfile)) {
                int port = exFeed.start(0);
                exFeed.arm(exArchive);
                String q = "?packageType=firmware&packageName=strix%20OS&glassesType=S3&deviceType=android&versionCode=";
                String h = " HTTP/1.1\r\nHost: 127.0.0.1:" + port + "\r\n\r\n";
                OfficialOtaFeed.Reply okR = exFeed.reply("GET " + OfficialOtaFeed.PATHS[0] + q + "01.00.07.0022" + h);
                java.util.Map<String, Object> body = BoundedJson.map(BoundedJson.read(okR.body));
                java.util.Map<String, Object> data = BoundedJson.map(body.get("data"));
                if (okR.code != 200 || !"0100070022".equals(data.get("versionName")) || ((Number) data.get("versionCode")).longValue() != 100070022L)
                    throw new AssertionError("EX CROWN2-R2 update response");
                OfficialOtaFeed.Reply wrongR = exFeed.reply("GET " + OfficialOtaFeed.PATHS[0] + q + "01.00.07.0015" + h);
                if (BoundedJson.map(BoundedJson.read(wrongR.body)).get("data") != null)
                    throw new AssertionError("10715 query matched EX 10722");
            }
            exArchive[0] ^= 1;
            try { OtaPackage.verify(exArchive, exProfile); throw new AssertionError("Tampered EX archive accepted"); } catch (IOException expected) {}
            System.out.println("EX CROWN2-R2 (1.0.7.22) archive and all 19 payloads verified");
        }
        java.nio.file.Path directory = Files.createTempDirectory("crown2-download-");
        java.nio.file.Path saved = directory.resolve(Crown2Release.FILE_NAME);
        try {
            expectInvalidSavedArchive(directory);
            Crown2Release.saveVerified(archive, directory);
            Crown2Release.verifySaved(directory);
            if (!java.util.Arrays.equals(archive, Files.readAllBytes(saved)))
                throw new AssertionError("Local import did not persist the verified archive");
            byte[] changed = archive.clone();
            changed[0] ^= 1;
            try {
                Crown2Release.saveVerified(changed, directory);
                throw new AssertionError("Changed local archive accepted");
            } catch (IOException expected) {
                if (!java.util.Arrays.equals(archive, Files.readAllBytes(saved)))
                    throw new AssertionError("Failed import displaced the previous archive");
            }
            Files.delete(saved);
            Crown2Release.saveVerified(new java.io.ByteArrayInputStream(archive), directory);
            if (!java.util.Arrays.equals(archive, Files.readAllBytes(saved)))
                throw new AssertionError("Downloaded archive changed on disk");
            try {
                Crown2Release.saveVerified(new java.io.ByteArrayInputStream(new byte[]{0}), directory);
                throw new AssertionError("Incomplete download accepted");
            } catch (IOException expected) {
                if (!java.util.Arrays.equals(archive, Files.readAllBytes(saved)))
                    throw new AssertionError("A failed download replaced the verified archive");
            }
            Files.write(saved, changed);
            expectInvalidSavedArchive(directory);
        } finally {
            Files.deleteIfExists(saved);
            Files.deleteIfExists(directory);
        }
        archive[0] ^= 1;
        try {
            OtaPackage.verify(archive, profile);
            throw new AssertionError("Changed CROWN2 archive accepted");
        } catch (IOException expected) {
            // A single changed byte invalidates the release identity.
        }
        System.out.println("Published CROWN2 archive and all 19 payloads verified");
    }

    private static void verifyFeed(byte[] archive, OtaProfile profile) throws IOException {
        try (OfficialOtaFeed feed = new OfficialOtaFeed(() -> 1000L, () -> true, true, profile)) {
            int port = feed.start(0);
            feed.arm(archive);
            String query = "?packageType=firmware&packageName=strix%20OS&glassesType=S3&deviceType=android&versionCode=";
            String host = " HTTP/1.1\r\nHost: 127.0.0.1:" + port + "\r\n\r\n";
            OfficialOtaFeed.Reply reply = feed.reply("GET " + OfficialOtaFeed.PATHS[0] + query + "01.00.07.0015" + host);
            java.util.Map<String, Object> body = BoundedJson.map(BoundedJson.read(reply.body));
            java.util.Map<String, Object> data = BoundedJson.map(body.get("data"));
            if (reply.code != 200 || !"0100070015".equals(data.get("versionName"))
                    || ((Number) data.get("versionCode")).longValue() != 100070015L)
                throw new AssertionError("CROWN2 update response");
            OfficialOtaFeed.Reply wrong = feed.reply("GET " + OfficialOtaFeed.PATHS[0] + query + "01.00.06.0011" + host);
            if (BoundedJson.map(BoundedJson.read(wrong.body)).get("data") != null)
                throw new AssertionError("10611 query matched CROWN2");
        }
    }

    private static void expectInvalidSavedArchive(java.nio.file.Path directory) throws IOException {
        try {
            Crown2Release.verifySaved(directory);
            throw new AssertionError("Missing or changed saved archive passed verification");
        } catch (IOException expected) {
            // Verification must fail before the UI reports a saved candidate as ready.
        }
    }
}
