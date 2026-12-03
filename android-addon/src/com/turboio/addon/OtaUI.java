package com.turboio.addon;
import android.app.*;

final class OtaUI {
 static boolean supportsCrown2() {
  try { return "1.0.30".equals(HostAbi.get().version); }
  catch (IllegalStateException unknownHost) { return false; }
 }

 static void show(Activity a){
  // A stale journal from an old TAP1 self-sender run blocks every build (via critical()) and
  // cannot be completed by this TVP2 build; explain the way out before any upgrade screen.
  OtaController.init(a);if(OtaController.busy()){EditorialUI.notice(a,OtaController.staleJournalNote());return;}
  if (supportsCrown2()) { showCrown2(a); return; }
  if(OfficialOtaBridge.enabled()){OfficialOtaBridge.show(a);return;}if(OfficialOtaPreparation.enabled()){OfficialOtaPreparation.show(a);return;}
  EditorialUI.notice(a,"TVP2 只走官方升级单次授权（GUARD）构建；旧自发包流程已停用");
 }

 private static void showCrown2(Activity activity) {
  EditorialUI.Screen screen = new EditorialUI.Screen(activity, "CROWN2 实验固件");
  screen.body.addView(EditorialUI.text(activity, "Android 1.0.30（523）· Strix OS 1.0.7.15 · CROWN2", 15, EditorialUI.INK));
  screen.body.addView(EditorialUI.text(activity,
      "OTA 更新通道未就绪。当前 Android 构建尚未接入可提交 CROWN2 的更新服务。",
      15, EditorialUI.INK));
  android.widget.TextView result = EditorialUI.text(activity, "", 15, EditorialUI.INK);
  screen.body.addView(result);
  java.nio.file.Path directory = activity.getFilesDir().toPath();
  EditorialUI.button(activity, screen.body, "下载并校验发布包", true,
      () -> checkCrown2(activity, screen, result, "正在下载并校对发布包…", "下载失败。可重试或选择本地 ZIP。",
          () -> Crown2Release.download(directory)));
  EditorialUI.button(activity, screen.body, "校验并保存本地 ZIP", false, () -> {
   if (!screen.body.isEnabled()) return;
   DocumentPicker.pick(activity, OtaProfile.CROWN2_10715.zipSize,
       bytes -> checkCrown2(activity, screen, result, "正在校对固件清单与载荷…", "导入失败。请核对发布包和可用存储空间。",
           () -> Crown2Release.saveVerified(bytes, directory)));
  });
  android.widget.TextView start = EditorialUI.button(activity, screen.body, "开始更新", false, () -> {});
  start.setEnabled(false);
  start.setAlpha(0.5f);
  EditorialUI.button(activity, screen.body, "返回 Turbo IO", false, screen.dialog::dismiss);
  checkCrown2(activity, screen, result, "正在检查已保存的固件…", "没有可用的 CROWN2 ZIP。请导入本地 ZIP 或下载发布包。",
      () -> Crown2Release.verifySaved(directory));
 }

 private interface ArchiveCheck {
  void run() throws java.io.IOException;
 }

 private static void checkCrown2(Activity activity, EditorialUI.Screen screen, android.widget.TextView result,
                                 String progress, String failure, ArchiveCheck check) {
  if (!screen.dialog.isShowing() || !screen.body.isEnabled()) return;
  screen.body.setEnabled(false);
  result.setText(progress);
  new Thread(() -> {
   String message;
   try {
    check.run();
    message = "CROWN2 已保存至应用，清单和 19 个载荷校验通过。";
   } catch (java.io.IOException e) {
    message = failure;
   }
   final String status = message;
   activity.runOnUiThread(() -> {
    if (!screen.dialog.isShowing()) return;
    result.setText(status);
    screen.body.setEnabled(true);
   });
  }, "TurboIO-crown2-verify").start();
 }
}
