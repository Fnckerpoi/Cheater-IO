package android.widget;

public final class TextView {
    private CharSequence text = "";
    public void setText(CharSequence value) { text = value; }
    public CharSequence getText() { return text; }
}
