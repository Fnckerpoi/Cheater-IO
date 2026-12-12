# iOS 1.0.30（523）业务模块

安卓参照为 Cheater-IO 的 android 分支提交 4d18e2f。iOS 输入和 CROWN2 固件配对来自 Turbo-IO 发布 strix-10715-crown2。此目录提供 Swift Package 及可由 UIKit 宿主链接的 arm64 库。

## 构建和测试

从本目录运行以下命令。

~~~sh
python3 verify_input.py
swift test
./build.sh
~~~

校验器默认读取 official-apps/ios/1.0.30 中的原厂 IPA。也可传入文件路径。构建结果为 build/libTurboAssistant.dylib 和 build/TurboAssistant-Swift.h。Swift 工程可直接依赖本地 TurboAssistant 包。

## 接入应用源码

在手机扩展的前台场景创建并持有一个 `Host523.connect()` 返回值。该入口核对主应用的包标识、版本和构建号。原厂文件的 SHA-256 由构建前的 `verify_input.py` 单独校验。Swift 调用方导入 `TurboAssistant`，ObjC 调用方导入 `TurboAssistant-Swift.h` 并使用 `TIOHost523`。

| 手机扩展事件 | 接线方式 |
| --- | --- |
| 构建前台页面菜单 | 将 `menuAction(from: presenter)` 加入现有 UIMenu。用户点选后由 presenter 呈现模型、Cortrix、AA 和 SCADA 入口。 |
| 自有模型已启用，宿主已确认本轮为普通聊天 | 把本轮识别文本及完整原答传给 `chat(question:original:completion:)`。完成回调绑定原来的轮次。请求失败或正文为空时回传原答。新问题替换旧请求，宿主退出本轮时调用 `endChat()`。 |
| 收到有问必答事件 | 传入原始提示正文给 `proactiveHint(_:completion:)`。回调交回产生该提示的事件。宿主结束提示会话时调用 `endHints()`。 |
| 镜片字幕会话已就绪 | 用 `bindCaptions(_:)` 注册当前会话的更新与关闭处理并保留返回的令牌。收到 nil 时请求关闭该会话的字幕。离开或断连时用该令牌调用 `unbindCaptions(_:)`。迟到的旧令牌无法解绑新会话。 |
| 手机离开前台或场景销毁 | 应用离开前台时适配层取消问答、停止扫描、解除字幕绑定。返回前台后由宿主重新绑定已就绪的镜片。场景销毁时调用 `disconnect()`。 |

字幕清除回调表示宿主应发出清屏请求，镜片是否完成清屏须从设备验证。上面这些接口需由 523 手机扩展在对应事件上调用。

模型地址支持 OpenAI-compatible 基础地址与完整 chat/completions 地址。本版模型回复使用非流式请求。MCP 使用 Streamable HTTP，支持 JSON/SSE、命名空间发现与查询。模型与 MCP 凭据保存在设备钥匙串。设置的 HTTP 模型端点会明文传送问题及已配置的凭据。

AA 页面在应用内打开 AA 官方 Web 工作台，沿用网站的登录和会话操作。安卓原生 DSH 桥的会话绑定、语音派发及镜片工作台卡片仍需单独适配。SCADA 使用前台广播扫描，按扫码凭据保存防重放计数，读数达到近距条件后才交给字幕回调。

## 验收状态

本目录尚未接入可安装的 523 雷鸟宿主。需要在对应的手机扩展工程接入上述事件后，验证两类问答、账号登录和派发、ESP32 广播接收与镜片显示及退出。原厂 IPA 校验、库编译和协议测试各自独立。实机检查使用配套 CROWN2，业务库构建不涉及刷机。
