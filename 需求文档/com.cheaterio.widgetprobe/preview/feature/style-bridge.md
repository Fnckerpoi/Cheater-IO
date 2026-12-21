# write-probe · 复用现有 ProbeScene

手机沿用 Scroll → Column → 标题、隐藏输入框、按钮行、状态、提示。输入框与按钮高 44，按钮间距 8。状态区高 48，字号 15，颜色 #90efce。绑定 pairingStatus 和 liveStatus。镜片 LensCheck 无写入场景，原有前台双栏保持不变。参考 HTML 只展示此次改动的局部。

沿用同一状态行。收到新输入即替换旧成功或失败状态，无额外弹窗或节点。
