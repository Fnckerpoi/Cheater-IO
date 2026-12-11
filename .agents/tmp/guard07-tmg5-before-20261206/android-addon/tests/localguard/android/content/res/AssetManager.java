package android.content.res;

public final class AssetManager {
    public String[] list(String path) {
        String marker = System.getProperty("ota.test.marker", "");
        return "turboio".equals(path) && !marker.isEmpty() ? new String[]{marker} : new String[0];
    }
}
