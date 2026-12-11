package com.turboio.addon;

import android.app.*;
import android.widget.TextView;
import java.io.File;

final class OtaUI {
    static void show(Activity a) {
        // A stale journal from an old TAP1 self-sender run blocks every build (via
        // critical()) and
        // cannot be completed by this TVP2 build; explain the way out before any
        // upgrade screen.
        OtaController.init(a);
        if (OtaController.busy()) {
            EditorialUI.notice(a, OtaController.staleJournalNote());
            return;
        }
        if (OfficialOtaBridge.enabled()) {
            OfficialOtaBridge.show(a);
            return;
        }
        if (OfficialOtaPreparation.enabled()) {
            OfficialOtaPreparation.show(a);
            return;
        }
        showLocalArchives(a);
    }

    static void showLocalArchives(Activity a) {
        EditorialUI.Screen screen = new EditorialUI.Screen(a, "本地实验固件");
        File directory = a.getExternalFilesDir("firmware");
        if (directory == null) {
            screen.body.addView(EditorialUI.text(a, "固件存储目录不可用", 14, EditorialUI.MUTED));
            return;
        }
        java.util.List<String> candidates = new java.util.ArrayList<>();
        for (OtaProfile candidate : OtaProfile.localArchiveCandidates()) candidates.add(candidate.token);
        TextView status = EditorialUI.text(a, "可导入 " + String.join("、", candidates) + "。保存位置：" + directory.getAbsolutePath(),
                14, EditorialUI.MUTED);
        screen.body.addView(status);
        EditorialUI.button(a, screen.body, "选择并校验实验固件 ZIP", true,
                () -> DocumentPicker.pick(a, Crown2Release.MAX_ZIP_SIZE, bytes ->
                        run(a, screen, status, () -> Crown2Release.saveVerified(bytes, directory.toPath()).token)));
        EditorialUI.button(a, screen.body, "校验已保存的固件", false,
                () -> run(a, screen, status, () -> Crown2Release.verifySaved(directory.toPath())));
        EditorialUI.button(a, screen.body, "下载并校验 CROWN2 发布版", false,
                () -> run(a, screen, status, () -> {
                    Crown2Release.download(directory.toPath());
                    return OtaProfile.CROWN2_10715.token;
                }));
    }

    private interface Check {
        String run() throws Exception;
    }

    private static void run(Activity a, EditorialUI.Screen screen, TextView status, Check check) {
        status.setText("正在准备并校验固件…");
        new Thread(() -> {
            String message;
            try {
                message = check.run() + " · 本机归档及全部载荷校验通过。";
            } catch (Exception e) {
                message = "固件下载、读取或校验失败；未发起安装。";
            }
            String result = message;
            a.runOnUiThread(() -> {
                if (screen.dialog.isShowing())
                    status.setText(result);
            });
        }, "CheaterIO-archive-check").start();
    }
}
