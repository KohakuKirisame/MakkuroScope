<img src="Resources/AppIcon.svg" alt="" width="92" align="right">

# MakkuroScope

[English](README.md) · 简体中文

**原生 macOS 系统监视与硬件检测工具。** 查看 Apple 芯片的性能、找出占用资源的进程，检查端口和线缆协商出的供电档位与链路速率。遇到间歇性断连时，可以录制会话、回放事发前后的读数，再导出报告。支持窗口、菜单栏和终端三种使用方式。

[官网与截图](https://makkuroscope.app/zh) · [最新版本](https://github.com/KohakuKirisame/MakkuroScope/releases/latest) · [提交问题](https://github.com/KohakuKirisame/MakkuroScope/issues/new)

[下载 MakkuroScope 1.0.1（Apple 芯片）](https://github.com/KohakuKirisame/MakkuroScope/releases/download/v1.0.1/MakkuroScope-1.0.1-arm64.dmg) · macOS 14 或更高版本 · [更新说明](https://github.com/KohakuKirisame/MakkuroScope/releases/tag/v1.0.1)

打开 DMG，将 **MakkuroScope** 拖入**应用程序**文件夹。升级时先退出正在运行的应用，再替换旧版。命令行工具和中英文说明文件都在 **Command Line Tools** 文件夹中。

## Gatekeeper

1. 在**应用程序**中打开 **MakkuroScope**。如果 macOS 提示无法验证应用，先关闭提示框。
2. 打开**系统设置 → 隐私与安全性**，向下滚动到**安全性**，找到 MakkuroScope 的拦截提示。
3. 点按**仍要打开**，按提示完成身份验证，再点按**打开**。

## 查看硬件

- **性能** — 切换整体和 CPU 核心簇视图，查看 CPU、GPU 和神经网络引擎的活动率、活跃频率和模型估算功率。跟踪内存压力、压缩、交换空间、存储容量、物理磁盘流量和网速。
- **进程** — 按名称或 PID 筛选，再按 CPU 占用、内存、GPU 时间、CPU 功率或累计 CPU 能耗排序。
- **传感器** — 按键名搜索 AppleSMC 读数，或按温度、电压、功率和风扇转速筛选。风扇数据只读。
- **端口与线缆** — 查看 USB-C 和 MagSafe 连接，检查 USB4、雷雳和 DisplayPort 链路、通道数、E-marker 声明及控制器故障。给线缆命名，对比不同连接会话，查看稳定性评分依据的计数器。
- **有线以太网** — 对照包括 10GbE 及更高速率在内的支持模式、当前协商速率、双工模式、MTU 和实测流量。使用 USB 网卡时，还可检查上游 USB 链路是否限速。协商模式可以帮助判断传输介质，网线类别仍需另行验证。
- **SD 卡** — 空槽时也可检查内置 SDXC 读卡器。插卡后可查看卡类型、速度等级、UHS-II 支持情况、实际模式、容量、文件系统、写保护和实时读写速率。
- **供电与电池** — 对比充电器提供的 USB-PD 档位、选中的合约和实时功率，查看电池健康度与充电限制。图表展示峰值、按时间加权的平均值及观测期间的累计能量。
- **显示器** — 沿内置 HDMI 或转接器追踪连接，查看热插拔状态、分辨率、刷新率、HDR 和压缩。显示器 EDID 可提供 TMDS 和 FRL 上限。内部 DisplayPort 桥接速率描述 Mac 一侧的链路，HDMI 线缆额定规格仍标为未知。
- **设备** — 浏览 USB 设备树，按名称或 ID 搜索，标注连接路径、查看描述符并导出 SVG 或 JSON。USB 存储读写速率和延迟与预测带宽、供电预算限制分开展示。
- **接口** — 查看具名硬件属性和计数器，比较不同 Mac 机型及 macOS 构建版本的快照，在本地维护带有证据和验证状态的兼容性矩阵。

可用读数随 Mac 机型和 macOS 版本而变化。应用在需要时使用私有接口，缺失读数显示为不可用。充电路径电阻估算包括电源、线缆和接头。要估算线缆本身的电阻，请输入两端仪表同步测得的读数。

## 构建与运行

需要 macOS 14 或更高版本，以及支持 Swift 6 的 Xcode。原生应用和命令行工具没有第三方依赖，社区服务单独使用 JavaScript 依赖。

```sh
make app
open dist/MakkuroScope.app
```

运行 `make dmg` 将应用和命令行工具打包成磁盘映像。开发签名可在 Git 忽略的 `Signing.local.mk` 中设置 `CODE_SIGN_IDENTITY := Apple Development`。有多个签名身份时，请填写证书指纹。多次构建时保持签名身份和应用位置一致。未设置时使用临时签名，命令行传入的 `CODE_SIGN_IDENTITY` 优先。

首次启动时选择语言、外观、配色、窗口或菜单栏模式以及是否显示桌宠。接口分享和使用统计可分别选择，新安装默认都关闭。点按**完成设置**后保存选择并开始监控。从 1.0 之前的版本升级时，设置向导会显示一次并沿用现有偏好。

选择**使用菜单栏**，点按波形图标即可打开面板。选择**使用窗口**恢复主窗口和程序坞图标。应用会记住上次的模式。在**设置 → 通用 → 开机自启动**中启用登录时打开。如果 macOS 要求批准，请点按**打开“登录项”设置…**。

在**自定义**中分别调整主窗口和菜单栏面板的固定读数及顺序。菜单栏图标旁最多显示三项数值，全部移除即可只保留图标。关闭面板后，应用继续读取固定的传感器和电源数据。录制或温度提醒开启时也会持续监测温度。按 **⌘R** 完整刷新。

在**设置 → 通用 → 采集间隔**中选择预设或输入 0.5 到 60 秒之间的数值，步长为 0.1 秒，默认 2 秒。按回车或移开焦点即可应用。窗口、菜单栏、桌宠和飞行记录器共用此设置，热插拔和手动刷新会立即触发采集。命令行、受控实验和统计上报各自独立调度。

实时读数和图表的更新不会打断菜单与输入。较长的间隔更省电，也可能错过短暂事件。诊断使用的采样中断判定阈值至少为采集间隔的 1.5 倍，睡眠后会重置采样基线。

## 语言、外观与桌宠

从侧栏或菜单栏面板进入**设置**，也可在窗口中按 **⌘,**。应用默认跟随系统首选语言，支持 English、简体中文、繁體中文、Français、Deutsch、日本語 和 Español。系统首选语言不受支持时使用英语。

外观支持**跟随系统**、**浅色**和**深色**。可以选择五套配色，或分别设置浅色和深色模式的背景色与强调色。将 JPEG、PNG、TIFF、HEIC、AVIF、AV1 静态图或 WebP 拖入背景区域即可调节透明度。应用会保存一份长边不超过 4,096 像素的本地副本。

点按窗口或菜单栏面板**左上角的吉祥物**打开**关于 MakkuroScope**。即使隐藏桌宠，头像仍跟随你选择的角色。动画和徽标会响应充电、录制、检查、受控实验和硬盘测试等活动。再次点按吉祥物或选择**换一句**即可抽取新的彩蛋。75 句原创台词会打乱顺序，整轮抽完前不会重复。按 **Esc** 关闭。

彩蛋下方显示当前软件版本。点按**检查更新**时，应用才会向 GitHub 查询最新正式版。如果有新版，点按下载链接前往 GitHub，下载并安装新的 DMG。

进入**设置 → 桌宠**，点按缩略图即可在小煤球、雾雨魔理沙、泡狐龙、法仆塔和已导入的角色之间切换。四个内置角色各有九种动画状态、十六个注视方向和实时状态徽标。应用会记住你的选择。打开**桌宠**开关后，角色会显示在其他窗口上方。

拖动桌宠可调整位置，单击查看台词，右键打开选项。随机台词每 8 到 20 分钟出现一次，可关闭。最多显示六项读数，默认显示电池充电功率和 AppleSMC 系统功率（PSTR）。缺失读数以短横线显示。

点按**导入…**选择本机的 Codex 或 Petdex 桌宠，也可以拖入桌宠文件夹、`pet.json`、ZIP 压缩包或 PNG/WebP 精灵图。导入后会自动启用新角色。通过缩略图移除本地副本时，原文件保留。

内置和导入的桌宠均使用 `pet.json` 清单和八列透明精灵图，单格为 192 × 208 像素。第 1 版尺寸为 1,536 × 1,872，第 2 版增加两行注视方向，尺寸为 1,536 × 2,288。内置资源见 [Sources/Kotodama/Pets](https://github.com/KohakuKirisame/MakkuroScope/tree/main/Sources/Kotodama/Pets)。

## 排查问题

1. 在**历史记录**中给会话命名，选择**开始录制**。遇到异常时添加标记。切换到菜单栏模式后会继续录制，直到停止或退出。
2. 选择已保存的会话，按时间、端口、设备或指标筛选，然后拖动图表或回放。选择一个事件可对照事件前后各 60 秒内最近的样本。回放会压缩较长的空白时段。
3. 在**诊断**中查看可能原因、置信度、证据和建议检查项。在**提醒**中设置反复断连、协议降级、供电变化和温度异常的 macOS 通知。同时出现的事件可能各有原因。
4. 将快照、会话或匹配的诊断结论导出为 CSV、JSON 或文本。会话导出包含全部匹配页。

**硬盘测试**测量符合条件的外置物理卷上的顺序文件吞吐量。选择 256 MiB、1 GiB 或 4 GiB，核对目标后确认。测试会写入临时文件、同步落盘、回读并校验内容。写入速率包含同步时间，读取速率包含校验时间。对比测试时应使用相同大小和缓存策略。结果反映本次存储路径和负载，线缆额定规格单独显示在**端口**中。

## 探索硬件接口

打开**接口**，采集当前机型、芯片、系统版本、构建号和可用读数。按属性或服务搜索，也可以筛选未知字段。保存两份快照后，比较新增、缺失、疑似改名、结构变化以及可能的单位变化。疑似改名的字段保留两份原始记录。

**含义未知**表示已观测到但尚未解释的字段，**未找到**表示完成扫描后仍缺失的已知属性，**不可用**表示当前没有读数。选择**标注含义**可以指定物理量、可选单位或自定义解释。在**我的标注**中编辑或清除标签。标注只适用于机型、芯片、系统构建号和字段结构均匹配的记录。

可以把数值字段与参考测量配对，或确认运行 5 到 30 秒的**受控负载实验**。可选单个 CPU 工作线程、Metal GPU 计算、64 MiB 内存流量或符合条件的外置存储卷。存储实验会反复读取并校验一个 8 MiB 的临时文件，结束后清理。每次实验前后各有 3 秒的基线和恢复阶段，可随时取消。

选择对负载有响应的字段，查看测量、可能的含义与置信度。与已知指标吻合仍需进一步验证单位。保存快照即可保留观测结果。在**兼容性**中管理已验证、推断、失败、未验证和不可用的能力。快照、自定义标注和兼容性矩阵都保留在本机。

## 社区与隐私

[近一周和近一月统计](https://makkuroscope.app/zh#usage) · [滚动统计 JSON](https://makkuroscope.app/v3/statistics) · [接口变化](https://makkuroscope.app/zh/diagnostics#interfaces) · [兼容性汇总](https://makkuroscope.app/zh/diagnostics#compatibility)

日常监控离线运行。在**数据分享**中分别选择是否发送硬件兼容性报告和每日使用统计，两项默认关闭。每次发送私有诊断报告都需要单独确认。**社区**只在你主动加载时获取公开数据。

- **硬件兼容性** — 选择**仅发送一次**，或为当前及未来的 macOS 版本开启自动分享。报告包含 Mac 机型、macOS 版本、接口类型、可用字段名和仅用于该系统版本的随机回执。可在本地预览 JSON。测量值、自定义探针、保存的快照和证据笔记都留在本机。
- **接口变化** — Worker 对比同一机型、同一组探针在相邻已观测 macOS 版本上的结果，标出未知类型码和可能新增或消失的接口。每侧至少要有五个符合条件的安装实例。一侧至少观测到五次且覆盖率达到 80%，另一侧为零，才会标记变化。硬件、权限和驱动变化都会影响可见性。接口变化和人工核实的兼容性报告分开展示。
- **分享报告** — 选择诊断结论或录制片段，预览将发送的完整 JSON，再授权发送给开发者。完整报告在私有后台最多保存 90 天。在**我的报告**中可以创建有效期为 1 到 168 小时的链接、撤销链接或删除报告。新旧链接均只展示协议名称、线缆类型和问题类别。请保留本机钥匙串中的管理凭据。
- **已核实的兼容性** — 向社区贡献结论需要另行授权并经开发者审核。同一机型、macOS 主版本、协议或线缆类型以及兼容性结论至少有五份有效报告后才会公开。厂商和产品 ID 保留在私有后台。
- **首次上报** — 启用使用统计后，应用在首次实时采样时用专属随机安装标识查询近期记录。若近 30 天没有记录，立即提交首份汇总，然后继续采集。UTC 当日结束后只补交新增观测。手动发送预览会结束当天采集。发送失败时使用相同内容重试，最长保留 35 天。
- **滚动统计** — 打开**社区 → 加载公开数据**，选择**近一周**或**近一月**。应用和官网都按 UTC 日期统计含今天在内的 7 天或 30 天。刷新后即可看到新接收的汇总。每个参与的安装实例在窗口内计一次，机型和版本占比取各字段最近上报的值。功率、速率和吞吐量分别按有效样本计算。只有一个安装实例参与时，公开分布也会反映它的机型、版本和测量区间。
- **去重** — 服务端为各安装维度分别保存独立摘要和最近上报日期。按天汇总的直方图不包含安装标识。每日清理会移除超过 30 天的滚动记录。关闭使用统计会清除本机安装标识，重新开启会生成新标识，可能再次计入同一安装。

1.0.1 使用 `/v3/statistics`。1.0.0 读取 `/v1/statistics`，沿用五份安装实例的公开门槛。旧客户端在 UTC 当日结束后发送，月标识在跨月或升级时可能让同一安装被计入两次。

关闭任一自动上传选项会停止重试并清除对应的待发报告。已计入的汇总无法撤回。应用提交的内容排除序列号、硬件 UUID、用户路径、网络标识、进程列表、原始日志和自由文本。Worker 在欧盟区域的 D1 数据库中分开保存汇总计数、去重回执和私有报告。GitHub Actions 负责部署，每日 UTC 03:17 发布自然周期和接口汇总。

**请求日志**。[Cloudflare Workers Logs](https://developers.cloudflare.com/workers/observability/logs/workers-logs/) 记录全部调用的元数据。请求头可能包含客户端 IP 地址。查询参数会脱敏，调用日志不包含请求体和响应体。日志存储由 Cloudflare 账户设置管理，与欧盟 D1 数据库分开。

## 终端

以下示例使用仓库构建产物。如果使用 DMG 中的命令行工具，请将 **Command Line Tools** 文件夹复制到本机，在该目录打开终端，并将 `dist/makkuro` 替换为 `./makkuro`。

```sh
dist/makkuro
dist/makkuro --json > snapshot.json
dist/makkuro --inspect ports
dist/makkuro --inspect cables
dist/makkuro --inspect cards --json
dist/makkuro --inspect displays
dist/makkuro --dashboard --processes --sort memory --limit 8
dist/makkuro --language zh-Hans --live --metrics cpu,memory --count 3
dist/makkuro --list-metrics
dist/makkuro --live --interval 1 --count 10 --metrics cpu,gpu,ane.watts,memory --json
dist/makkuro --watch --metrics disk.read,disk.write,network.in,network.out
dist/makkuro --processes --filter Safari --sort gpu --json
dist/makkuro --topology svg > devices.svg
dist/makkuro --topology json > devices.json
dist/makkuro interfaces > before.json
dist/makkuro interfaces > after.json
dist/makkuro interface-diff before.json after.json --format text
dist/makkuro compatibility --format csv > compatibility.csv
```

命令行工具独立跟随系统首选语言，不支持时使用英语。可以用 `--language` 指定 `system`、`en`、`zh-Hans`、`zh-Hant`、`fr`、`de`、`ja` 或 `es`。请将 `MakkuroScope_Kotodama.bundle` 与可执行文件放在同一目录。指标 ID、结构化输出和导出报告保留原始格式。

`--inspect cables` 只选择活动连接，`--inspect ports` 还包括空槽和未启用的链路。以太网编号取 macOS 接口单元号加一，更换网卡后可能变化。使用 `--list-metrics` 查找 `sdxc.1.read` 和 `ethernet.1.in` 等端口指标，再在**自定义**中固定或传给 `--live --metrics`。

`--live` 输出每一帧，`--watch` 输出初始状态和达到显示精度的变化。两者都支持每行一个 JSON 对象。`--count` 按观测次数计数，包含无变化的观测。速率计算需要两次读数。

### 报告与已保存的会话

```sh
dist/makkuro report --format csv > snapshot.csv
dist/makkuro sessions --format json
dist/makkuro session "$SESSION_ID" --port "USB-C 1" --format json > history.json
dist/makkuro session "$SESSION_ID" --metric cpu --format csv > cpu.csv
dist/makkuro diagnoses "$SESSION_ID" --format text > findings.txt
```

将 `SESSION_ID` 设为 `makkuro sessions` 返回的会话 ID。使用 `--from` 和 `--through` 指定包含时区的 ISO 8601 时间戳。读取已保存的会话不会启动新录制。

## 读数说明

- CPU 活动率按核心活跃时间计算，频率按各活跃状态的驻留时间加权。IOReport 的能量差用于计算采样间隔内的平均功率。每个引擎和核心簇都需要匹配的计数器。缺失读数显示为短横线，在 JSON 中省略。
- 进程列表中 100% CPU 对应一个逻辑核心。GPU 时间会累加并行队列，因此可以超过 1,000 ms/s。进程功率和能耗只统计 CPU 部分。可用字段受权限和驱动支持影响。
- 内存使用二进制单位，磁盘和网络速率使用十进制字节每秒。存储容量指启动卷，I/O 速率来自物理磁盘以及以太网或 Wi-Fi 接口。
- 标有 **≈** 的传感器系列名称根据 SMC 键名推断，每项读数都会显示原始键名。

## 本地数据

只有打开进程页面或在命令行指定 `--processes` 时才会采集进程信息。**复制 JSON** 排除进程数据。进程页的**复制列表**包含筛选后的名称和 PID。应用不采集命令行参数和环境变量。

飞行记录器和通知分别授权，默认关闭。会话保存在 `~/Library/Application Support/MakkuroScope/FlightRecorder.sqlite3`，直到手动删除。录制内容包括性能和功率读数、固定的传感器、USB 名称和路径、端口状态、事件、备注及诊断结论，排除进程列表、原始日志、硬件 UUID 和序列号字段。应用最多保留 100 次已完成的硬盘测试，删除测试结果不会修改被测卷。

每份线缆档案最多保留 200 次连接记录。自动匹配需要唯一的线缆身份，无法识别的线缆可在每次连接时手动指定。路径别名和显示偏好保存在本机。

根据控制器顺序匹配的 PD 计数器标记为推断值，不参与评分。稳定性评分为已评估连接中未记录到故障计数增量的比例，受可用计数器和观测时间影响。JSON 省略缺失读数和本地匹配键。导出文件可能包含设备名称和路径，分享前请检查。

## 许可与项目参与

MakkuroScope 使用 [GNU Affero General Public License 第 3 版](LICENSE)（AGPL-3.0-only）。

在官方项目协作流程中，维护者禁止 Anthropic、其代表以及使用 Anthropic 产品或服务的人员获取 MakkuroScope、开发衍生作品或再分发软件。范围包括 Claude、Claude Code、API 和由 Anthropic 模型提供支持的集成。这项[参与政策](CONTRIBUTING.md)不改变接收者依据 AGPLv3 享有的权利。
