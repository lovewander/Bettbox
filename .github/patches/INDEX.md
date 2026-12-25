# External Patches Index (`.github/patches/`)

本目录存放所有**外置安全修复、Bug 修复与构建优化补丁**，与上游 `appshubcc/Bettbox` 源码完全解耦。
- **不直接修改上游源码文件**：日常可直接 Sync 上游 `main` 分支而零冲突。
- **构建时自动生效**：`.github/workflows/build-manual.yml` 在编译前自动执行 `bash .github/scripts/apply-patches.sh` 按编号顺序应用全部 `.patch`。
- **下次 Sync 后复查指南**：如果上游已合入某项修复（导致该 `.patch` 冲突或提示已应用），直接删除对应 `.patch` 文件并更新本索引表即可。

**基准上游提交**：`cb6a28a`（基于 `appshubcc/Bettbox` `main`）

---

## 补丁清单

| 编号 | 补丁文件 | 涉及目标文件 | 严重度 | 修复内容摘要 | 上游已修复判定标志（Sync 后速查） |
|---|---|---|---|---|---|
| 01 | `01-setup-helper-skip-core-rebuild.patch` | `setup.dart` | High / CI | 将 `if (actualOut == 'helper')` 移至 `Build.buildCore(...)` 之前，避免 `--out helper` 重复编译并覆盖已签名的 `BettboxCore.exe`。 | `setup.dart` 中 `actualOut == 'helper'` 已位于 `Build.buildCore` 之前。 |
| 02 | `02-windows-inno-setup-security.patch` | `windows/packaging/exe/inno_setup.iss` | Critical / High | 1. `GenerateAuthKey` 改用 `BCryptGenRandom`（修复未 `Randomize` 导致全球固定 `HELPER_AUTH_KEY`）；<br>2. `sc config/create` 使用双引号转义 `binPath= "\"...\""`（修复 CWE-428）；<br>3. `IsProcessRunning` 改用 `tasklist /nh /fo csv`（修复 25 字符截断 `BettboxDevHelperService.exe`）；<br>4. 升级取消/失败时在 `DeinitializeSetup` 恢复 HelperService 自启；<br>5. 校验现有 64 位 Hex `AuthKey` 并给 `schtasks /TN` 加引号。 | `inno_setup.iss` 已使用 CSPRNG、`binPath= "\"`、CSV `tasklist` 与 `DeinitializeSetup`。 |
| 03 | `03-windows-helper-service-security.patch` | `services/helper/Cargo.toml`<br>`services/helper/src/ops.rs`<br>`services/helper/src/ipc.rs`<br>`services/helper/src/rpc.rs`<br>`services/helper/src/service/windows.rs` | Critical / High | 1. `start_core` 强制校验目标路径等于 `current_exe().parent()` 下的受信任核心并去除 `\\?\` 前缀（防任意路径/DLL 劫持）；<br>2. 以 `FILE_SHARE_READ` 打开并保持句柄至 `spawn()` 完成（消除 TOCTOU）；<br>3. 移除可被伪造体积+mtime 绕过的 `FILE_HASH_CACHE`；<br>4. 同一 `PROCESS` 锁内先停旧进程再启新进程并记录 `CoreJob::bind` 失败日志；<br>5. `is_dev_mode()` 仅校验可执行文件名含 `Dev`（防止环境变量污染），`ipc.rs` 增加 10s 读写超时；<br>6. `rpc.rs` 降级编码改用 `serde_json::json!`；<br>7. 服务错误日志迁至 `%ProgramData%\Bettbox\logs`（脱离全局可写 `C:\Windows\Temp`）；<br>8. 移除未使用的 `fs2` 依赖。 | `ops.rs` 无 `FILE_HASH_CACHE`、采用 `share_mode(FILE_SHARE_READ)` 与受信任目录校验。 |
| 04 | `04-go-core-concurrency-and-security.patch` | `core/hub.go`<br>`core/server.go`<br>`core/toolbox/tool_proxy.go`<br>`core/lib_android.go`<br>`core/Clash.Meta/hub/route/server.go` | High / Medium | 1. `hub.go`：`handleUpdateExternalProvider` 加 `runLock` 读 Map（防并发读写 Fatal Panic）；`handleChangeProxy` 前置 JSON/空指针检查、类型安全断言与 `recover()`；<br>2. `server.go`：`readFrame(c)` 读取局部变量消除竞态；<br>3. `tool_proxy.go`：移除 `CONNECT` 后多余 `Peek`+`Write`（修复重复发送缓冲数据 Bug）；<br>4. `lib_android.go`：`runTime` 改为 `atomic.Int64`、`TunHandler.close()` 先停监听再带 3s 超时等 JNI 回调（超时不释放 `callback` 避免 UAF）、`currentConfig == nil` 关闭 `fd`、`fd == 0` 释放 JNI callback；<br>5. `route/server.go`：将 `/debug`（pprof & GC）移入 `authentication(secret)` 鉴权组。 | 上述 5 个 Go 文件对应函数均已修复竞态、重复写入与 `/debug` 鉴权。 |
| 05 | `05-android-vpn-stability-and-security.patch` | `android/app/src/main/AndroidManifest.xml`<br>`android/.../services/BettboxVpnService.kt`<br>`android/.../plugins/VpnPlugin.kt`<br>`android/.../plugins/AppPlugin.kt`<br>`android/.../services/FairMemoryHelper.kt`<br>`android/.../MainActivity.kt`<br>`android/core/src/main/cpp/jni_helper.cpp` | High / Medium | 1. `AndroidManifest.xml` 增加 `android:allowBackup="false"`；<br>2. `BettboxVpnService.kt` 修复冷启动先置 `hasStartedForeground = true` 导致跳过 `Service.startForeground()` 的崩溃、用 `serviceScope` 并在 `onDestroy` 取消、`unregisterReceiver` 加 `runCatching`；<br>3. `VpnPlugin.kt` 在 `!canStart` 交接前关闭已 `detachFd()` 的 TUN `fd`（防黑洞泄漏，且避免与 Go 侧重复关闭）、`!tunStarted` 时清理服务状态、切换模式前停旧服务、`handleStop` 在 `finally` 重置状态；<br>4. `AppPlugin.kt` 仅对本插件 `requestCode` 返回 `true`（防吞掉其他插件回调）、`installApk` 异常时 `abandonSession`；<br>5. `FairMemoryHelper.kt` `onReceive` 加 `runCatching` 防畸形广播崩溃、去掉 `FLAG_ONEWAY` 后多余 `readException()`；<br>6. `MainActivity.kt` 在 `onDestroy` 清理 `hapticsChannel` 防 Activity 泄漏；<br>7. `jni_helper.cpp` 补 `jni_catch_exception` 与 `DeleteLocalRef`。 | 上述 Android 文件对应崩溃/泄漏点均已修复。 |
| 06 | `06-flutter-dart-bugs-and-security.patch` | `lib/common/system/windows.dart`<br>`lib/common/system.dart`<br>`lib/controller.dart`<br>`lib/common/scroll.dart`<br>`lib/common/smooth_scroll.dart`<br>`lib/manager/smart_auto_stop_manager.dart`<br>`lib/manager/android_manager.dart`<br>`lib/common/updater.dart`<br>`lib/controller/app_update.dart`<br>`lib/common/media_unlock_checker.dart`<br>`lib/common/media_unlock_checker/cn.dart`<br>`lib/views/profiles/edit_profile.dart`<br>`lib/common/future.dart` | High / Medium | 1. `windows.dart`：`binPath` 双引号转义、`schtasks` 参数加引号与 XML 转义；<br>2. `system.dart`：macOS `osascript` 改用 `on run argv` 防注入、`_isSetuidRootOwned` 精确校验 setuid 位；<br>3. `controller.dart`：修复 macOS/Linux 首次 TUN 授权后 `_fastStart()` 不启动代理；<br>4. `scroll.dart` / `smooth_scroll.dart`：`ReverseScrollPosition` 增加 `_disposed` 检查、`_tick` 无效状态停 Ticker；<br>5. `smart_auto_stop_manager.dart`：`ref.listenManual` 移入 `initState()`；<br>6. `android_manager.dart`：`dispose` 取消 `debouncer`、去重 `initProvider` 监听、检查 `box.attached`；<br>7. `updater.dart` / `app_update.dart`：桌面更新目录移至 `homeDirPath/update`（Android 保持私有 `cacheDir` 兼容 `FileProvider`）、下载后写入 `.sha256` sidecar 并在安装前离线复核 SHA-256、加 `_isInstallingUpdate` 防重入锁、弹窗后重读最新状态、清理 macOS 临时挂载目录、校验 `chmod` 返回值、移除 `rpm --force`；<br>8. `cn.dart` 修复 `(ts % 16)` 常量循环改用 `Random()`；`edit_profile.dart` 补 `mounted` 判断；`future.dart` 仅在原 `future` 完成时取消 `Timer`。 | 上述 Dart 文件对应安全与生命周期问题均已修复。 |
| 07 | `07-windows-linux-native-misc.patch` | `windows/CMakeLists.txt`<br>`windows/runner/flutter_window.cpp`<br>`linux/my_application.cc` | Low / Bug | 1. `CMakeLists.txt` 删除重复的 `BettboxCore.exe` `install` 规则；<br>2. `flutter_window.cpp` `WM_FONTCHANGE` 分支补 `flutter_controller_` 判空；<br>3. `linux/my_application.cc` 适配本仓库 `ExternalControl` 的 `control.token` 鉴权。 | 上游已删除重复 install 与补判空；`my_application.cc` 需随本仓库 `external_control.dart` Token 机制保留。 |

---

## 说明：仍保留在 Fork 自身源码中的早期自定义修复（非本次外置补丁）

以下 5 项已在早期直接提交于本仓库 `main`（均位于 `cb6a28a` 之前，未受本次外置补丁影响）：
1. `lib/common/path.dart`：`controlTokenFilePath`
2. `lib/common/external_control.dart`：桌面外部控制随机 Token 鉴权与单行长度限制
3. `core/server.go`：`connMu` 锁保护与去除 `panic`（本次补丁 04 进一步完善为 `readFrame(c)`）
4. `lib/common/utils.dart`：`ENC2~` 加密格式
5. `lib/common/request.dart`：`_getPrimaryIpSources()` 改用 GeoJS HTTPS

> 待后续可选评估项（本次未强行改动以避免影响现有快捷方式/第三方插件行为）：
> - `AndroidManifest.xml` 中 `TempActivity`（若不使用桌面快捷方式/外部自动化工具，可进一步改为 `exported="false"`）；
> - `lib/common/request.dart:665-666` 与 `core/toolbox/speedtest.go:77` 剩余的 `http://ip-api.com`（若找到稳定 HTTPS 替代源可再替换）。
