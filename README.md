# 浮光监控

轻量 macOS 原生单行悬浮条：可自定义币种（默认 BTC、ETH，最多 8 项）和本机 CPU、GPU、内存放在同一个半透明胶囊里。无第三方运行依赖。

![浮光监控实机运行效果：macOS 菜单栏 BTC 行情与悬浮监控条](docs/screenshot.png)

*本机真实菜单栏及浮窗截图组合，背景仅用于展示。*

## 系统要求与安装

- **最低支持目标：macOS 13.0 Ventura**（应用 `Info.plist` 与 Mach-O 最低部署目标均为 13.0）。
- **v1.0.0 发布包：Apple Silicon（arm64）**，不包含 Intel/x86_64。实机已在 Apple Silicon Mac mini、macOS 15.8.3 上验证；未逐一测试 macOS 13/14 或所有机型。
- GPU 利用率读取系统公开的 IOKit 驱动统计；硬件或系统未提供时显示「—」，不伪造读数。无需管理员、屏幕录制或辅助功能权限。
- Release 的 `.dmg` 为本地 ad-hoc 签名构建，已通过 `codesign --verify`，**不是 Developer ID 签名，未经过 Apple 公证（notarization）**；系统安全策略可能阻止从网络下载的未公证应用。不要关闭 Gatekeeper；若被拦截，可从本仓库已审阅的源码在本机构建，或使用未来的正式签名、公证版本。

从本仓库的 Releases 下载 `FloatMonitor-v1.0.0-macos-arm64.dmg`，可下载对应 `.sha256` 文件做完整性校验（在同目录运行 `shasum -a 256 -c FloatMonitor-v1.0.0-macos-arm64.dmg.sha256`）。打开 DMG，将「浮光监控.app」拖到 Applications，打开应用。卸载时退出应用并移除该应用即可；设置与图标缓存在用户目录。

## 启动与使用

如需从源码构建，先准备 Xcode 或 Apple 命令行工具，在本目录运行 `./build.sh`，然后双击 `build/浮光监控.app`。首次出现在屏幕右上角，可按住整条拖动，退出后会记住位置。右键悬浮条，可调整透明度、复位或退出。在「管理币种」搜索并添加币种，移除、上移或下移排列，顺序与选择自动保存；在「菜单栏显示」里分别勾选任一已选币种、CPU、GPU、内存，所选指标合成一个原生菜单栏项目；默认显示 BTC（如果 BTC 不在所选列表，则显示首个可用合约）。关闭最后一项后，保留一个常驻菜单栏图标，点击仍可打开设置、显示/隐藏悬浮条、退出。每一项的选择会自动保存。不会自动开机启动。

默认跨普通桌面置顶，也请求显示在其他应用的原生全屏空间。锁屏、系统安全界面和某些独占全屏应用不保证覆盖。显示器布局改变后，屏外窗口会自动回到可见区域。

## 读数

- 币种目录来自币安官网的 [U 本位合约 Exchange Information](https://developers.binance.com/docs/derivatives/usds-margined-futures/market-data/rest-api/Exchange-Information)，只支持 TRADING 状态、USDT 报价及保证金、PERPETUAL 类型。行情统一由 [U 本位合约 Symbol Price Ticker V2](https://developers.binance.com/docs/derivatives/usds-margined-futures/market-data/rest-api/Symbol-Price-Ticker-v2) 每 5 秒单次只读 HTTPS 请求，使用最新合约成交价，不使用 Kraken、现货、标记价或其他报价。不需要 API Key，也不含交易功能。悬浮条与菜单栏省略重复 USDT 字样，悬停和设置说明合约来源。曾选但不再有活跃合约的币种显示不可用；倍数合约保持官方交易符号和真实未缩放价格。颜色与上次成功采样相比；失败时保留上次报价并用星号提示，首次失败显示破折号。
- 币种图标来自币安官方公开资产目录返回的 `bin.bnbstatic.com` 等已验证 CDN 地址。图标按 URL 缓存于内存和 `~/Library/Caches/local.floatmonitor.mac/icons`，磁盘 14 天、最多 64 个条目；失败退避 1 小时，有官方图标时悬浮条只显示图标和价格；无图标时显示完整币种 ticker。不在每 5 秒刷新时请求图标；重排、打开菜单或切换菜单栏显示都使用缓存。
- CPU 为 5 秒间隔内全机非空闲时间比例，第一次需要两个采样点。GPU 为 IOKit 的设备利用率；硬件未暴露此读数就显示「—」，多 GPU 取最高可用利用率。
- 内存為近似物理占用：(内部页 − 可清除页 + wired 页 + 压缩器的物理页) / 物理总内存，不含文件缓存。悬停显示 GiB；口径可能与活动监视器略有不同。
- 启动时采样一次，随后每 5 秒刷新；网络请求不重叠、约 5 秒超时。菜单栏显示直接使用同一批采样结果，不增加请求或定时器。系统休眠/负载可能推迟刷新。无需管理员、屏幕录制或辅助功能权限。

## 验证
```sh
./build.sh
build/浮光监控.app/Contents/MacOS/FloatMonitor --self-test
build/浮光监控.app/Contents/MacOS/FloatMonitor --diagnose
```
诊断模式约 5 秒，输出本机采样和公共行情，不保留网络数据。可添加 `--snapshot /tmp/float-monitor.png` 单独导出面板，不截取桌面。正式应用不向第三方发送硬件指标、日志或账户信息。可运行 `build/浮光监控.app/Contents/MacOS/FloatMonitor --asset-diagnose --cache-dir build/icon-test-cache` 真实核验目录、图标和多币种报价；再次运行加 `--require-disk` 验证跨进程的图标磁盘命中。

## 打包发布

运行 `./package.sh`，脚本会在独立的 `build/release-work.*` 下编译、运行自测，生成带 Applications 快捷方式的压缩 DMG 和 SHA-256 校验文件，并只读挂载检验包内应用签名、架构与版本。产物位于 `build/releases/`，不进入 Git。

## 许可证

本项目原创源码与文档采用 [MIT + No Capture License（MITNC-1.1）](LICENSE)，SPDX 标识为 `LicenseRef-MITNC-1.1`。采用[上游 v1.1 正式文本](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)，仅替换版权持有人。NC 在此表示 No Capture，并非 Creative Commons 的 NonCommercial。非排除主体可在遵守许可条件的前提下使用、修改、分发及商用。

本许可证是基于 MIT 的 **source-available（源码可见）** 自定义许可证，而非标准 MIT 或 OSI 认可的开源许可证。v1.1 按行为而非固定公司名单界定排除主体：对利用公开第三方作品训练或委托训练通用 AI 模型的受控集团，如其对公众的合法研究施加不对称限制或对前沿能力实施不对称 VIP 门槛，则适用第 2 节的排除与权利保留；具体定义、适用范围、例外、安全港、善意交易及恢复条件以 [LICENSE](LICENSE) 为准。

符合条件的独立用户仍可为自身非排除目的使用第三方 AI 工具；该服务仅可在第 2(d) 节约定的临时推理、短暂缓存及法定日志范围内处理，不因此获准将作品留存或用于训练等其他排除用途。

本次更新仅适用于当前版本，不追溯改变已经按 MITNC-1.0 获得的副本的既有许可。此许可证只适用于本项目有权授权的原创内容，不改变第三方币种图标、商标、系统框架及其他第三方内容的原有权利与许可；这些内容不因本许可证而被重新授权。
