package com.turboio.addon;

import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import javax.net.ssl.HttpsURLConnection;

final class Crown2Release {
    static final String FILE_NAME = OtaProfile.CROWN2_FILE_NAME;
    static final String R2_FILE_NAME = OtaProfile.CROWN2_R2_FILE_NAME;
    private static final String DOWNLOAD = "https://api.github.com/repositories/1361315456/releases/assets/804049746";

    static void download(Path directory) throws IOException {
        HttpsURLConnection connection = (HttpsURLConnection) new URL(DOWNLOAD).openConnection();
        try {
            connection.setConnectTimeout(15000);
            connection.setReadTimeout(30000);
            connection.setInstanceFollowRedirects(true);
            connection.setRequestProperty("Accept", "application/octet-stream");
            connection.setRequestProperty("User-Agent", "TurboIO-Android/1.0.30");
            if (connection.getResponseCode() != HttpsURLConnection.HTTP_OK) throw new IOException("Release download failed");
            try (InputStream in = connection.getInputStream()) {
                saveVerified(BoundedHTTP.read(in, OtaProfile.CROWN2_10715.zipSize), directory, OtaProfile.CROWN2_10715);
            }
        } finally {
            connection.disconnect();
        }
    }

    static final int MAX_ZIP_SIZE;
    static {
        int max = 0;
        for (OtaProfile candidate : OtaProfile.localArchiveCandidates()) max = Math.max(max, candidate.zipSize);
        MAX_ZIP_SIZE = max;
    }

    static String fileName(OtaProfile profile) {
        return profile.archiveFileName();
    }

    static OtaProfile saveVerified(InputStream in, Path directory) throws IOException {
        return saveVerified(BoundedHTTP.read(in, MAX_ZIP_SIZE), directory);
    }

    static OtaProfile saveVerified(byte[] bytes, Path directory) throws IOException {
        IOException mismatch = null;
        for (OtaProfile candidate : OtaProfile.localArchiveCandidates()) {
            if (bytes == null || bytes.length != candidate.zipSize) continue;
            try {
                OtaPackage.verify(bytes, candidate);
            } catch (IOException e) {
                mismatch = e;
                continue;
            }
            return save(bytes, directory, candidate);
        }
        if (mismatch != null) throw mismatch;
        throw new IOException("固件归档大小与已审核候选不符");
    }

    static OtaProfile saveVerified(byte[] bytes, Path directory, OtaProfile candidate) throws IOException {
        if (candidate == null || !candidate.hasLocalArchive()) throw new IOException("未登记的本地实验候选");
        OtaPackage.verify(bytes, candidate);
        return save(bytes, directory, candidate);
    }

    private static OtaProfile save(byte[] bytes, Path directory, OtaProfile candidate) throws IOException {
        Path partial = Files.createTempFile(directory, "crown2-", ".part");
        try {
            Files.write(partial, bytes);
            Files.move(partial, directory.resolve(fileName(candidate)),
                    StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            return candidate;
        } finally {
            Files.deleteIfExists(partial);
        }
    }

    static void verifySaved(Path directory, OtaProfile candidate) throws IOException {
        try (InputStream in = Files.newInputStream(directory.resolve(fileName(candidate)))) {
            OtaPackage.verify(BoundedHTTP.read(in, candidate.zipSize), candidate);
        }
    }

    static String verifySaved(Path directory) throws IOException {
        java.util.List<String> verified = new java.util.ArrayList<>();
        for (OtaProfile candidate : OtaProfile.localArchiveCandidates()) {
            Path archive = directory.resolve(fileName(candidate));
            if (Files.notExists(archive)) continue;
            verifySaved(directory, candidate);
            verified.add(candidate.token);
        }
        if (verified.isEmpty()) throw new IOException("尚未保存已审核的本地实验固件");
        return String.join("、", verified);
    }

    private Crown2Release() {}
}
