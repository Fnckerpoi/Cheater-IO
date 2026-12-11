package com.turboio.addon;

import android.app.Activity;

final class OtaUI {
    static void show(Activity activity) {
        OtaController.init(activity);
        if (OtaController.busy()) {
            EditorialUI.notice(activity, OtaController.staleJournalNote());
        } else if (OfficialOtaBridge.enabled()) {
            OfficialOtaBridge.show(activity);
        } else if (OfficialOtaPreparation.enabled()) {
            OfficialOtaPreparation.show(activity);
        } else {
            EditorialUI.notice(activity, "实验固件升级需要 Turbo GUARD 构建。");
        }
    }
}
