package android.app;

import android.content.DialogInterface;

public class Dialog implements DialogInterface {
    private boolean showing = true;
    private OnDismissListener onDismiss;
    public void setOnDismissListener(OnDismissListener listener) { onDismiss = listener; }
    public boolean isShowing() { return showing; }
    public void dismiss() { showing = false; if (onDismiss != null) onDismiss.onDismiss(this); }
}
