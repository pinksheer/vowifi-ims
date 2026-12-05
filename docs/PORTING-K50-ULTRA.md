# Redmi K50 Ultra / Android 15 / CTExcel 测试记录

最新状态（2026-12-05）：用户确认移植后在 Redmi K50 Ultra（diting）上运行一切正常，当前项目仅适配此机型。下文保留 2026-12-04 起的测试与排查记录，其中的阶段性问题和待验证项为当时状态。不代表其他 ROM 或运营商也已通过测试。

## 设备与接入环境

| 项目 | 实测值 |
| --- | --- |
| 型号 / 代号 | Redmi K50 Ultra，22081212C / diting |
| SoC / 架构 | SM8475 / arm64-v8a |
| 系统 | Android 15 / API 35，HyperOS OS3.0.1.0.VLFCNXM |
| Root | KernelSU 3.3.1，Shell 的 root 与 `su 1000` 均可用 |
| 原生 IMS | `org.codeaurora.ims` |
| SIM | 英国 CTExcel，归属 PLMN 234-33，位于卡槽 1 |
| ePDG | `epdg.epc.mnc033.mcc234.pub.3gppnetwork.org` |
| 网络 | 电脑热点共享英国代理出口；手机侧无需 NetProxy |

测试前，CTExcel 已通过原生 IMS 使用 IWLAN。未安装 `app.vowifi`，运营商 IMS 覆盖为空。以此作为恢复原生时的对照。

## 已完成的验证

- 在目标系统上以 uid 1000 实际启动项目的 RootHelper。
- 列出并核对 SIM 鉴权、活动订阅列表、逻辑通道、WLAN 通话开关、跨卡开关、VoLTE 开关和语音服务状态覆盖的方法签名。
- 确认 `MmTelFeature.setCallAudioHandler`、两种 `notifyIncomingCall` 和所需的媒体参数构造方法存在。
- 从本机 `framework.jar` 生成 IMS 编译桩，IMS 服务的全部 Java 实现编译通过。
- `go vet ./...` 通过；`go test ./ike ./ims ./esim ./carrier` 全部通过。
- 在手机上运行项目独立 CLI：EAP-AKA 成功，IKE / ESP 隧道取得 IPv6 和 P-CSCF 地址。
- 独立 IMS 注册成功，使用 SIP TCP 和 `hmac-sha-1-96/aes-cbc`，注册有效期 2400 秒；保持 5 秒后正常注销退出。
- 测试没有拨打电话或发送短信。退出后读取到 CTExcel 原生语音状态仍为在服务、数据技术为 IWLAN、WLAN 通话开关开启。
- AAR、APK 和 KernelSU 模块构建通过。APK 签名、16 KB 原生库对齐、模块 ZIP 完整性及 APK 内容一致性检查通过。

安装后已确认：模块 APK 从 `/system/priv-app/VoWiFi/VoWiFi.apk` 加载，具备 SYSTEM、PERSISTENT 和 PRIVILEGED 标记；KernelSU root 授权后，系统 IMS 绑定到 `app.vowifi`，应用注册成功并向系统上报 IWLAN 语音能力。应用使用 Android 网络解析即可连接，无需启用 CLI 使用的 DoH 绕行。

更新启动脚本并重启后，应用保留 root 授权；首次解锁、重新启用模块后，CTExcel 专用配置被正确匹配，系统 IMS 再次接管并通过 TCP 注册成功，`ims.active=true`、`engine.registered=true`、`rootError` 为空。

早期实际呼出测试发现自动挂断，当时还不能视为通话适配完成。日志显示空闲时隧道也会在注册后约 30 秒收到 ePDG Delete；一次拨号恰逢重连而提示未注册，另一次已启动 AMR 12.2 kbit/s 音频、收发少量 RTP 后因隧道删除而挂断。当时正在区分协议链路与原生 IMS 并发接入的影响。

进一步对照中，独立 CLI 的纯隧道与完整 IMS 注册均保持 45 秒并正常退出，没有上述删除。清理原生服务状态后，应用注册曾持续超过 9 分钟；888 通话持续约 40 秒，用户确认能听到语音提示，日志记录 RTP 收 1900 包、发 1995 包。该次通话以手动重启连接结束，不能视为网络自动挂断。

在上述早期测试阶段，来电、稳定的双向音频、蓝牙与短信仍待验证，当时的注册成功记录不足以证明这些功能已通过测试。后续整体运行情况以本文开头的最新用户确认状态为准。

## 构建

最终模块 v0.4.2 已移除旧 ColorOS 图标适配中的跨卡通话开关修改，以及旧版运营商名称覆盖清理和对应的 Go / RootHelper 接口。保留通用的 IWLAN / CROSS_SIM 注册上报、主用户限制、常驻进程和本机原生 WFC 交接。Windows 构建脚本可添加 `-BuildType release` 生成发布版 APK 并打包模块。

构建使用 Go 1.27.4、JDK 21、SDK android-37.0、NDK 28.2.13676358 和仓库的 Gradle Wrapper。`compileSdk 37` 是构建依赖，应用的 `minSdk 31` 允许在 Android 15 上运行。

生成本机 IMS 编译桩的方法见 [PORTING.md](PORTING.md#32-android-版本)。本机生成时有文档所述两个旧 compat 类的预期编译错误；需额外单独编译生成的 `java/lang/invoke/LambdaMetafactory.java`，否则后续 Java lambda 编译会报缺少 `metafactory`。

Windows 下，先设置 SDK、JDK 路径，再运行：

```powershell
.\tools\build_windows.ps1 -AndroidSdk $env:ANDROID_HOME -JavaHome $env:JAVA_HOME -GoExecutable .\tools\build\toolchains\go\bin\go.exe
```

如已在 PATH 中安装正确版本的 Go，可省略 `-GoExecutable`。脚本输出 `dist/vowifi-ims-module.zip`；已有 AAR 时可用 `-SkipCore` 跳过 Go 库重建。

本次构建另存为 `dist/vowifi-ims-k50-ultra-a15-ctexcel-test.zip`，SHA-256：

```text
cf7ef8a91f8480517d896dfbe54b95714c4e13dd8d25236902fff6d0ed6bd761
```

## 调试工具的 DNS

`CGO_ENABLED=0` 构建的独立 CLI 在此机上使用默认 Go DNS 时尝试访问 `[::1]:53` 并失败。测试时显式添加 `-dns doh` 即可。

应用已有 Android Network 解析回调，因此这个 CLI 现象不能直接视为应用的系统 DNS 故障。不要因此硬编码某个 ePDG IP。

调试命令中的 `<subId>` 需按当前活动订阅读取，不能把本次测试的值写死：

```sh
vwcli connect <subId> -epdg epdg.epc.mnc033.mcc234.pub.3gppnetwork.org -dns doh -hold 2s
vwcli ims <subId> -epdg epdg.epc.mnc033.mcc234.pub.3gppnetwork.org -dns doh -tcp -hold 5s
```

## KernelSU 挂载依赖

本机最初没有安装元模块。KernelSU 3.x 需要挂载元模块才能把本项目的 `system/priv-app/VoWiFi` 作为系统应用加载，见 [KernelSU 官方说明](https://kernelsu.org/guide/metamodule.html)。

已下载并校验 `meta-overlayfs` 1.3.1，SHA-256 与上游 GitHub Release 提供的摘要一致：

```text
279d85a6a35724dfcf8aa1137a9630c7e989e154b94543517c539ee70f9b8811
```

首次安装元模块后，KernelSU 会阻止继续安装普通模块，要求先重启应用元模块变更。需要按“安装元模块 → 重启 → 安装 VoWiFi 模块 → 重启”的顺序进行。

## 本机安装与恢复注意事项

- 首次重启后需要先解锁主用户，让应用创建凭据加密存储，再在 KernelSU 中允许「WiFi 通话」(`app.vowifi`) 获取 root。Shell 的授权不会自动授予应用。
- 应用没有 Activity，不能弹出运行时权限请求。本次补充了 `module/service.sh`：开机后为应用授予录音权限；Android 13 及更新系统另授予通知权限。KernelSU root 授权仍由用户决定。
- 更新后的启动脚本已安装并重启验证，模块日志确认自动授予录音、通知权限；手机上脚本和 APK 的 SHA-256 与测试包中内容一致。首次解锁前，应用尚未启动是预期现象，当前启动脚本仍可能将它记为“App 未运行”。
- “恢复手机原生通话”测试中，模块成功停止、清除运营商级 IMS 覆盖并保持原来的 WLAN 通话开关状态；再次启用模块也能重新注册成功。
- **恢复限制**：本机在飞行模式下交还服务后，原生 IMS 未自动重新注册，切换 WLAN 通话开关仍未恢复。不能把“IMS 覆盖已清除”当作“原生通话已可用”；这种情况下需要重启手机，等待原生服务重新注册。
- 已实测这个恢复路径：保持模块暂停并重启后，原生 `org.codeaurora.ims` 重新注册成功，`isImsRegistered` 为 true，语音在服务、数据技术为 IWLAN。

## 首次接管修订

测试包加入了原生 WFC 运行时能力的交接：接管前，通过 `setVoWiFiNonPersistent` 请求当前原生提供者退出 VoWiFi，随后绑定本模块；交还卡槽后，若用户原来的 WLAN 通话开关仍为开启，则请求原生提供者重新启用。该接口保留用户的持久开关与 VoLTE 设置，语义见 [AOSP Android 15 ImsManager](https://android.googlesource.com/platform/frameworks/opt/net/ims/+/refs/tags/android-15.0.0_r1/src/java/com/android/ims/ImsManager.java)。

同时补充接管结果检查：绑定未成功时请求恢复原生 WFC，避免继续把失败当作成功；“同步高清通话”按恢复标记只尝试一次，避免 ROM 一直报告 VoLTE 开启时反复交还、接管卡槽。

已安装修订并重启：首次解锁前原生 IMS 正常注册，首次解锁后模块自动执行交接并注册成功。用户持久 WLAN 通话、VoLTE 开关均仍为开启，“同步高清通话”保持关闭。持续连接和恢复流程仍在验证，不能把此前版本的语音测试直接作为修订版完整验收。

原始框架、接口检查结果和包含 SIM 信息的调试日志仅保存在被 `.gitignore` 排除的 `tools/build/k50-preflight/`，不应随模块发布。
