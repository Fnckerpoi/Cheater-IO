package com.turboio.addon;

import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.FileTime;
import java.util.Comparator;
import java.util.stream.Stream;
import java.util.zip.ZipFile;

public final class Crown2R2PreparedDirectoryTest {
    private static final OtaProfile R2 = OtaProfile.CROWN2_R2_10715;

    private static void unpackFixture(Path archive, OtaProfile profile, Path directory) throws IOException {
        OtaPackage.verify(Files.readAllBytes(archive), profile);
        try (ZipFile zip = new ZipFile(archive.toFile())) {
            for (String pin : profile.pins()) {
                String name = pin.split(" ")[0];
                try (InputStream member = zip.getInputStream(zip.getEntry(name))) {
                    Files.copy(member, directory.resolve(name), StandardCopyOption.REPLACE_EXISTING);
                }
            }
        }
    }

    private interface Snapshot {
        void read() throws IOException;
    }

    private static void expectFailure(Snapshot snapshot, String reason, String member) throws IOException {
        try {
            snapshot.read();
        } catch (IOException error) {
            OtaPackage.DiagnosticFailure diagnostic = new OtaPackage.DiagnosticFailure("SNAPSHOT", error);
            String actual = OtaPackage.safeFailure(diagnostic);
            if (!actual.equals("SNAPSHOT/IO/" + reason)) throw new AssertionError(actual);
            if (!OtaPackage.failedMember(diagnostic).equals(member)) throw new AssertionError("Wrong failed member for " + reason);
            return;
        }
        throw new AssertionError("Unexpectedly accepted preparation: " + reason);
    }

    public static void main(String[] args) throws IOException {
        Path root = Files.createTempDirectory("crown2-r2-preparation-");
        Path relative = Paths.get("app_flutter", "ota", R2.directory);
        Path directory = root.resolve(relative);
        Snapshot snapshot = () -> OtaPackage.freezePreparedDirectory(root, relative, R2);
        try {
            OtaProfile historical = OtaProfile.TMG4_3_10611;
            Path oldRelative = Paths.get("files", "ota", historical.directory);
            Path oldDirectory = Files.createDirectories(root.resolve(oldRelative));
            unpackFixture(Paths.get(args[2]), historical, oldDirectory);
            if (OtaPackage.freezePreparedDirectory(root, oldRelative, historical).profile != historical) {
                throw new AssertionError("10611 snapshot did not match its candidate");
            }
            expectFailure(snapshot, "PATH_MISSING", "");
            Files.createDirectories(directory);
            unpackFixture(Paths.get(args[0]), OtaProfile.CROWN2_10715, directory);
            expectFailure(snapshot, "MEMBER_HASH_MISMATCH", "OtaFileInfo.json");
            unpackFixture(Paths.get(args[1]), R2, directory);
            OtaPackage frozen = OtaPackage.freezePreparedDirectory(root, relative, R2);
            if (frozen.profile != R2 || frozen.size("nuttx_ap.bin") != R2.apSize) {
                throw new AssertionError("R2 snapshot did not match the reviewed candidate");
            }
            Path member = directory.resolve("smf.json");
            FileTime differentTime = FileTime.fromMillis(Files.getLastModifiedTime(member).toMillis() - 10000);
            expectFailure(() -> OtaPackage.freezeDirectory(directory, R2, stage -> {
                if (stage.equals("after-read:smf.json")) Files.setLastModifiedTime(member, differentTime);
            }), "MEMBER_READ_CHANGED", "smf.json");
            byte[] bytes = Files.readAllBytes(member);
            bytes[0] ^= 1;
            Files.write(member, bytes);
            expectFailure(snapshot, "MEMBER_HASH_MISMATCH", "smf.json");
            Files.write(member, new byte[0]);
            expectFailure(snapshot, "MEMBER_TYPE_OR_SIZE", "smf.json");
            Files.delete(member);
            expectFailure(snapshot, "MEMBER_MISSING", "smf.json");
            Files.write(directory.resolve("extra-private-file"), new byte[0]);
            expectFailure(snapshot, "MEMBER_EXTRA", "");
        } finally {
            try (Stream<Path> paths = Files.walk(root)) {
                for (Path path : (Iterable<Path>) paths.sorted(Comparator.reverseOrder())::iterator) {
                    Files.delete(path);
                }
            }
        }
        System.out.println("Verified the original 10611 preparation. R2 prepared directory: missing, previous CROWN2, matching R2, modification during read, wrong hash, wrong size, missing member and extra member checked");
    }
}
