package android.app;

public final class ActivityThread {
    private static final Application APP = new Application();
    public static Application currentApplication() { return APP; }
}
