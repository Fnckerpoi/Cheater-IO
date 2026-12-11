package com.turboio.addon;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;

public final class Crown2LocalImportTest {
    public static void main(String[] args) throws Exception {
        byte[] original = Files.readAllBytes(Paths.get(args[0]));
        byte[] r2 = Files.readAllBytes(Paths.get(args[1]));
        Path directory = Files.createTempDirectory("crown2-local-import-");
        Path originalFile = directory.resolve(Crown2Release.FILE_NAME);
        Path r2File = directory.resolve(Crown2Release.R2_FILE_NAME);
        try {
            Crown2Release.saveVerified(original, directory);
            Crown2Release.saveVerified(new ByteArrayInputStream(r2), directory);
            verifyFile(originalFile, original);
            verifyFile(r2File, r2);
            if (!Crown2Release.verifySaved(directory).equals("T10715-CROWN2、T10715-CROWN2-R2"))
                throw new AssertionError("Saved releases not recognized by the verifier");
            byte[] damaged = r2.clone();
            damaged[damaged.length / 2] ^= 1;
            for (byte[] invalid : new byte[][] {damaged, Arrays.copyOf(r2, r2.length - 1)}) {
                try {
                    Crown2Release.saveVerified(invalid, directory);
                    throw new AssertionError("Changed archive accepted");
                } catch (IOException expected) {
                    verifyFile(originalFile, original);
                    verifyFile(r2File, r2);
                }
            }
            System.out.println("Both releases accepted and kept separately. Modified and truncated R2 rejected.");
        } finally {
            Files.deleteIfExists(r2File);
            Files.deleteIfExists(originalFile);
            Files.delete(directory);
        }
    }

    private static void verifyFile(Path path, byte[] expected) throws IOException {
        if (!Arrays.equals(Files.readAllBytes(path), expected)) {
            throw new AssertionError("Saved archive differs: " + path.getFileName());
        }
    }
}
