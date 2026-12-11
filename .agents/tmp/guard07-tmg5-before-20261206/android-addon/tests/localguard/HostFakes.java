package com.turboio.addon;

import android.app.*;
import android.widget.*;
import java.util.*;
import java.util.function.*;

/** Record the actions that the real Bridge puts on its screen and in its confirmation dialog. */
final class EditorialUI {
    static final int INK = 0, MUTED = 1, LIME = 2;
    static final Map<String, Runnable> buttons = new LinkedHashMap<>();
    static Runnable confirmation;
    static String confirmationText;
    static String lastNotice = "";
    static LinearLayout visibleBody;
    static final class Screen {
        final Dialog dialog = new Dialog();
        final LinearLayout body = new LinearLayout();
        Screen(Activity host, String title) { buttons.clear(); confirmation = null; visibleBody = body; }
    }
    static TextView text(Activity host, String label, int size, int color) {
        TextView result = new TextView();
        result.setText(label);
        return result;
    }
    static TextView button(Activity host, LinearLayout layout, String label, boolean primary, Runnable action) {
        if (buttons.put(label, action) != null) throw new AssertionError("Duplicate control: " + label);
        return new TextView();
    }
    static void notice(Activity host, String message) { lastNotice = message; }
    static void confirm(Activity host, String title, String message, Runnable action) {
        confirmationText = message;
        confirmation = action;
    }
}

// The existing otabridge NavReflect double routes this 523 send through OfficialOtaBridge.allowQueue.
final class HostAbi {
    static String manager() { return "com.ffalconxr.mercury.coreconnect.w"; }
    static String business() { return "lc.h"; }
    static String priority() { return "com.ffalconxr.mercury.coreconnect.b"; }
    static String message() { return "com.ffalconxr.mercury.coreconnect.v0"; }
    static String send() { return "v"; }
}
final class DisplayBridge { static boolean active() { return false; } }
final class HdCast { static boolean active() { return false; } }
final class TodoRuntime { static boolean busy() { return false; } }
final class DocumentPicker {
    static void pick(Activity host, int limit, Consumer<byte[]> answer) { throw new AssertionError("Unexpected document picker"); }
}
