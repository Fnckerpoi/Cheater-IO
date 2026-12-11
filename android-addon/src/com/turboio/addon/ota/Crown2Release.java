package com.turboio.addon;

import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import javax.net.ssl.HttpsURLConnection;

final class Crown2Release {
    static final String FILE_NAME = "T10715-CROWN2-public-ip-ececwxwv-lab.zip";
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
                saveVerified(in, directory);
            }
        } finally {
            connection.disconnect();
        }
    }

    static void saveVerified(InputStream in, Path directory) throws IOException {
        saveVerified(BoundedHTTP.read(in, OtaProfile.CROWN2_10715.zipSize), directory);
    }

    static void saveVerified(byte[] bytes, Path directory) throws IOException {
        saveVerified(bytes, directory, OtaProfile.CROWN2_10715);
    }

    static void saveVerified(byte[] bytes, Path directory, OtaProfile profile) throws IOException {
        OtaPackage.verify(bytes, profile);
        Path partial = Files.createTempFile(directory, "crown2-", ".part");
        try {
            Files.write(partial, bytes);
            Files.move(partial, directory.resolve(profile.archiveFileName()), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(partial);
        }
    }

    static void verifySaved(Path directory) throws IOException {
        verifySaved(directory, OtaProfile.CROWN2_10715);
    }

    static void verifySaved(Path directory, OtaProfile profile) throws IOException {
        try (InputStream in = Files.newInputStream(directory.resolve(profile.archiveFileName()))) {
            OtaPackage.verify(BoundedHTTP.read(in, profile.zipSize), profile);
        }
    }

    private Crown2Release() {}
}
