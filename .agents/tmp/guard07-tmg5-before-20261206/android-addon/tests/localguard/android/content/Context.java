package android.content;

import android.app.ActivityThread;
import android.content.pm.ApplicationInfo;
import android.content.res.AssetManager;
import java.io.*;
import java.nio.file.*;
import java.util.Properties;

/** Each JVM instance sees the app directory and journal left by the previous instance. */
public class Context {
    public static final String CLIPBOARD_SERVICE = "clipboard";
    private static final ClipboardManager clipboard = new ClipboardManager();
    public static int serviceStarts;
    public Object getSystemService(String name) { return CLIPBOARD_SERVICE.equals(name) ? clipboard : null; }
    public static Path root() { return Paths.get(System.getProperty("ota.test.root")); }
    public Context getApplicationContext() { return ActivityThread.currentApplication(); }
    public AssetManager getAssets() { return new AssetManager(); }
    public ApplicationInfo getApplicationInfo() {
        ApplicationInfo info = new ApplicationInfo();
        info.dataDir = root().toString();
        return info;
    }
    public File getExternalFilesDir(String type) {
        Path external = root().resolve("external");
        return (type == null ? external : external.resolve(type)).toFile();
    }
    public File getFilesDir() { return root().resolve("files").toFile(); }
    public ComponentName startForegroundService(Intent intent) { serviceStarts++; return null; }
    public SharedPreferences getSharedPreferences(String name, int mode) {
        Path file = root().resolve(name + ".properties");
        Properties data = new Properties();
        if (Files.exists(file)) {
            try (InputStream in = Files.newInputStream(file)) { data.load(in); }
            catch (IOException e) { throw new UncheckedIOException(e); }
        }
        return new SharedPreferences() {
            public String getString(String key, String fallback) { return data.getProperty(key, fallback); }
            public boolean getBoolean(String key, boolean fallback) { return Boolean.parseBoolean(getString(key, String.valueOf(fallback))); }
            public Editor edit() {
                Properties changes = new Properties();
                return new Editor() {
                    public Editor putString(String k, String v) { changes.setProperty(k, v); return this; }
                    public Editor putBoolean(String k, boolean v) { return putString(k, String.valueOf(v)); }
                    public boolean commit() {
                        data.putAll(changes);
                        try (OutputStream out = Files.newOutputStream(file)) { data.store(out, null); return true; }
                        catch (IOException e) { throw new UncheckedIOException(e); }
                    }
                    public void apply() { commit(); }
                };
            }
        };
    }
}
