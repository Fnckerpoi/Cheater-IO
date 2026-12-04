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
        EditorialUI.Screen screen = new EditorialUI.Screen(a, "CROWN2 固件准备");
        screen.body.addView(EditorialUI.text(a, "下载或选择 CROWN2 固件并校验。OTA 版本依据尚未确认，当前不能授权或开始升级。", 15, EditorialUI.INK));
        File directory = a.getExternalFilesDir("firmware");
        if (directory == null) {
            screen.body.addView(EditorialUI.text(a, "固件存储目录不可用", 14, EditorialUI.MUTED));
            return;
        }
        TextView status = EditorialUI.text(a, "保存位置：" + new File(directory, Crown2Release.FILE_NAME).getAbsolutePath(),
                14, EditorialUI.MUTED);
        screen.body.addView(status);
        EditorialUI.button(a, screen.body, "下载并校验 CROWN2", true,
                () -> run(a, screen, status, () -> Crown2Release.download(directory.toPath())));
        EditorialUI.button(a, screen.body, "选择并校验 CROWN2 ZIP", false,
                () -> DocumentPicker.pick(a, OtaProfile.CROWN2_10715.zipSize,
                        bytes -> run(a, screen, status, () -> Crown2Release.saveVerified(bytes, directory.toPath()))));
        EditorialUI.button(a, screen.body, "校验已保存的固件", false,
                () -> run(a, screen, status, () -> Crown2Release.verifySaved(directory.toPath())));
    }

    private interface Check {
        void run() throws Exception;
    }

    private static void run(Activity a, EditorialUI.Screen screen, TextView status, Check check) {
        status.setText("正在准备并校验固件…");
        new Thread(() -> {
            String message;
            try {
                check.run();
                message = "CROWN2 固件校验通过并已保存；尚未发起安装。";
            } catch (Exception e) {
                message = "固件下载、读取或校验失败；未发起安装。";
            }
            String result = message;
            a.runOnUiThread(() -> {
                if (screen.dialog.isShowing())
                    status.setText(result);
            });
        }, "TurboIO-crown2-prepare").start();
    }
}
