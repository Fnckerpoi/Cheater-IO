package android.widget;

import java.util.*;

public final class LinearLayout {
    public final List<TextView> children = new ArrayList<>();
    public void addView(TextView text) { children.add(text); }
}
