package android.content;

public final class ClipboardManager {
    public CharSequence copiedText;
    public int writes;
    public void setPrimaryClip(ClipData data) {
        copiedText = data.text;
        writes++;
    }
}
