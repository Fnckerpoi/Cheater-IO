package com.turboio.addon;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Paths;

public final class Crown2OtaProfileTest {
    public static void main(String[] args) throws Exception {
        byte[] archive = Files.readAllBytes(Paths.get(args[0]));
        String digest = OtaPackage.hash("SHA-256", archive);
        OtaProfile profile = OtaProfile.fromJournal(digest, "T10715-CROWN2");
        if (profile == null) throw new AssertionError("Published CROWN2 archive is unknown");
        OtaPackage verified = OtaPackage.verify(archive, profile);
        if (profile.pins().length != 20 || verified.size("nuttx_ap.bin") != 9397832)
            throw new AssertionError("Incomplete CROWN2 payload inventory");
        if (profile.hasOfficialVersions() || profile.acceptsQuery("01.00.07.0015"))
            throw new AssertionError("Archive verification must not authorize a device update");
        if (OtaProfile.OTA_ENTRY_CANDIDATE != OtaProfile.CROWN2_10715)
            throw new AssertionError("Official OTA entry still selects the TMG5 candidate");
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

    private static void expectInvalidSavedArchive(java.nio.file.Path directory) throws IOException {
        try {
            Crown2Release.verifySaved(directory);
            throw new AssertionError("Missing or changed saved archive passed verification");
        } catch (IOException expected) {
            // Verification must fail before the UI reports a saved candidate as ready.
        }
    }
}
