package android.os;

import java.io.File;

public final class Environment {
    public static final String DIRECTORY_DOWNLOADS = "Download";
    public static File getExternalStoragePublicDirectory(String name) { return android.content.Context.root().resolve(name).toFile(); }
}
