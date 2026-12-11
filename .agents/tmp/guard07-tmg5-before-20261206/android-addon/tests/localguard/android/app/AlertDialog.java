package android.app;

import android.content.*;

public final class AlertDialog extends Dialog {
    public static CharSequence[] choices;
    private static DialogInterface.OnClickListener choose;
    public static void select(int position) { choose.onClick(new AlertDialog(), position); }
    public static final class Builder {
        public Builder(Context context) {}
        public Builder setTitle(CharSequence title) { return this; }
        public Builder setSingleChoiceItems(CharSequence[] labels, int checked, DialogInterface.OnClickListener listener) {
            choices = labels;
            choose = listener;
            return this;
        }
        public Builder setNegativeButton(CharSequence label, DialogInterface.OnClickListener listener) { return this; }
        public AlertDialog show() { return new AlertDialog(); }
    }
}
