// SPDX-License-Identifier: AGPL-3.0-only
import scout from "../../Resources/Mascot.svg?url&no-inline";
import inspecting from "../../Resources/MascotInspect.svg?url&no-inline";
import resting from "../../Resources/MascotRest.svg?url&no-inline";
import { cable, icon, traces } from "./artwork.ts";
import { downloadUrl, releaseNotes, repo, version } from "./release.ts";

type Translate = (en: string, zh: string) => string;

function shot(t: Translate, name: string, alt: string) {
	return `<button class="screen" data-shot="${name}" aria-label="${t("Enlarge screenshot", "放大截图")} · ${alt}">
	<span class="chrome" aria-hidden="true"><i></i><i></i><i></i></span>
	<span class="still"><img width="1924" height="1420" src="/screens/${name}.png" alt="${alt}" ${name === "overview" ? 'fetchpriority="high"' : 'loading="lazy"'}></span>
	<span class="expand">${icon("expand")}</span></button>`;
}

function usage(t: Translate) {
	return `<section class="band" id="usage" aria-labelledby="usage-title"><div class="wrap">
	<div class="block-head"><h2 id="usage-title">${t("Community usage", "社区使用统计")}</h2>
	<div class="controls">
	<div class="toggle" role="radiogroup" aria-label="${t("Reporting period", "统计周期")}">
	<label><input id="weekly" type="radio" name="period" checked><span>${t("Last 7 days", "近一周")}</span></label>
	<label><input id="monthly" type="radio" name="period"><span>${t("Last 30 days", "近一月")}</span></label>
	</div>
	<span id="period" class="meta"></span>
	</div></div>
	<div id="highlights"><div id="status" role="status">${t("Loading statistics…", "正在加载统计…")}</div>
	<div id="model"></div><div id="osVersion"></div></div>
	<details id="more"><summary>${t("Full statistics and methodology", "完整分布与统计口径")}</summary>
	<p>${t("The last 7 and 30 days include today in UTC. Each opt-in installation counts once per window. Model and version shares use its latest reported values. Older clients rotate IDs each month and can count twice across a month boundary.", "近一周和近一月分别覆盖含今天在内的 7 天和 30 天，按 UTC 日期计算。每个自愿参与的安装实例在窗口内计一次，机型和版本取最近上报的值。旧版客户端每月轮换标识，跨月时可能重复计数。")}</p>
	<p>${t("A single participating installation is enough to publish a period or group. Power, speed and throughput use valid observations. Missing readings and private reports are excluded.", "每个周期和分组从首个自愿参与的安装实例起展示。功率、速率和吞吐量按有效观测样本计算。缺失读数和私有诊断报告不参与统计。")}</p>
	<div id="groups"></div>
	<div class="meta"><span id="updated"></span><a href="/v3/statistics">${t("Aggregate JSON", "汇总 JSON")}</a></div>
	</details></div></section>`;
}

type Example = {
	name: string;
	symbol: Parameters<typeof icon>[0];
	title: string;
	value: string;
	body: string;
	alt: string;
};

function examples(t: Translate, entries: ReadonlyArray<Example>) {
	return `<div class="example">
	<div class="choices">${entries
		.map(
			(entry, i) => `<div class="choice">
	<button aria-expanded="${i === 0}" aria-controls="note-${entry.name} view-${entry.name}" data-select="${entry.name}">${icon(entry.symbol)}<span>${entry.title}</span><b>${entry.value}</b></button>
	<p id="note-${entry.name}" ${i === 0 ? "" : "hidden"}>${entry.body}</p></div>`,
		)
		.join("")}</div>
	<div class="panels">${entries.map((entry, i) => `<div id="view-${entry.name}" ${i === 0 ? "" : "hidden"}>${shot(t, entry.name, entry.alt)}</div>`).join("")}</div>
	</div>`;
}

function inspector(t: Translate) {
	const entries = [
		{
			name: "contract",
			symbol: "power",
			value: "60 W",
			title: t("USB Power Delivery", "USB-PD 充电协议"),
			body: t(
				"This adapter advertises 100 W. The Mac selected 20 V at 3 A, a 60 W contract. Open Power & battery to compare the offered profiles with the one in use.",
				"充电器标称 100 W，Mac 选中了 20 V、3 A 的 60 W 档位。打开「电源与电池」，对照充电器提供的全部档位和当前合约。",
			),
			alt: t(
				"USB-C 1 power delivery with the selected 20 V, 3 A contract",
				"USB-C 1 供电详情，选中 20 V、3 A 的合约",
			),
		},
		{
			name: "links",
			symbol: "data",
			value: "20 Gb/s",
			title: t("USB4 link speed", "USB4 链路速率"),
			body: t(
				"The cable’s E-marker declares 40 Gb/s. The dock reports a 20 Gb/s limit and the link runs at 20 Gb/s in both directions. Check the lane counts in Ports, then run Drive test to measure file throughput.",
				"线缆的 E-marker 声明支持 40 Gb/s，扩展坞上限为 20 Gb/s。实际协商的收发速率均为 20 Gb/s。可在「端口」查看通道数，在「硬盘测试」中另测文件吞吐量。",
			),
			alt: t(
				"USB4 cable declaration, host and partner speeds, negotiated rates and lane counts",
				"USB4 线缆声明、主机和对端上限、协商速率与通道数",
			),
		},
		{
			name: "power",
			symbol: "wave",
			value: "34.2 W",
			title: t("Battery charging", "电池实测充电功率"),
			body: t(
				"The Mac draws 46.8 W at the DC input. The battery receives 34.2 W. Watch both meters as the workload changes and the battery fills.",
				"Mac 的直流输入为 46.8 W，其中电池接收了 34.2 W。观察负载和电量变化时两条功率曲线的走势。",
			),
			alt: t(
				"Measured system input and battery power with a charging history graph",
				"实测系统输入、电池功率和充电历史曲线",
			),
		},
		{
			name: "cables",
			symbol: "cable",
			value: "40 Gb/s",
			title: t("Cable comparison", "线缆对比"),
			body: t(
				"Name the cables on your desk. Compare the fastest link each one has established over USB or Thunderbolt, then check its connection history for faults.",
				"给桌上的线缆命名，对比 USB 和雷雳连接曾经协商出的最高速率，再查看每根线的连接历史和故障记录。",
			),
			alt: t(
				"Saved cable profiles for a dock, a Thunderbolt display and a portable SSD",
				"扩展坞、雷雳显示器和移动固态硬盘的线缆档案",
			),
		},
	] as const;
	return `<section class="wrap section" id="inspect">
	<h2>${t("What did your Mac negotiate?", "Mac 和设备协商出了什么？")}</h2>
	<p class="intro">${t("Follow a single setup from the charger to the battery and from the cable to the dock. The screenshots use sample readings.", "从充电器到电池，从线缆到扩展坞。用同一组模拟读数，看看应用如何展示这条连接。")}</p>
	${examples(t, entries)}
	</section>`;
}

function storage(t: Translate) {
	const entries = [
		{
			name: "sdxc",
			symbol: "sd",
			title: t("SD card inspection", "SD 卡检查"),
			value: "UHS-II",
			body: t(
				"Check whether the card and reader both support UHS-II and whether it’s active. Watch live transfers, check write protection, then select the mounted, writable card in Drive test.",
				"查看读卡器和卡片是否都支持 UHS-II，以及当前是否启用。还可以看实时读写曲线和写保护状态。内置卡槽中的可写 SD 卡挂载后，会自动出现在「硬盘测试」中。",
			),
			alt: t(
				"SDXC card in the built-in reader with UHS-II enabled and live read and write graphs",
				"内置读卡器中的 SDXC 卡已启用 UHS-II，顶部显示实时读写曲线",
			),
		},
		{
			name: "random",
			symbol: "random",
			title: t("4 KiB random I/O", "4 KiB 随机读写"),
			value: "5,120 IOPS",
			body: t(
				"Test one 4 KiB request at a time (QD1). This sample shows 5,120 reads per second (IOPS), or 21.0 MB/s. Compare reads and writes side by side.",
				"分别查看随机读写速度（MB/s）和每秒操作数（IOPS）。每次只发出一个请求（QD1），示例中的卡每秒读取 5,120 个 4 KiB 数据块，约合 21.0 MB/s。",
			),
			alt: t(
				"4 KiB random drive test with separate read and write results in IOPS and MB/s",
				"4 KiB 随机读写测试，分别显示读取与写入的 IOPS 和 MB/s",
			),
		},
		{
			name: "latency",
			symbol: "timer",
			title: t("Read and write latency", "读写延迟"),
			value: "5.82 ms",
			body: t(
				"Compare the mean with P50, P95 and P99. In this example, 4 KiB writes average 2.10 ms but reach 5.82 ms at P99. Each write includes a full sync. Read latency excludes verification.",
				"对照平均值和 P50、P95、P99，找出偶发的慢请求。图中 4 KiB 写入平均耗时 2.10 ms，P99 达到 5.82 ms。每次写入都计入完整同步时间，读取延迟不含校验时间。",
			),
			alt: t(
				"4 KiB latency test showing mean, P50, P95 and P99 read and write times in milliseconds",
				"4 KiB 延迟测试，显示读写平均耗时和 P50、P95、P99，单位为毫秒",
			),
		},
	] as const;
	return `<section class="band section" id="storage" aria-labelledby="storage-title"><div class="wrap">
	<h2 id="storage-title">${t("Test SD cards and external drives", "测试 SD 卡和外置硬盘")}</h2>
	<p class="intro">${t("Measure sequential speeds, random I/O and latency in Drive test. Check the target and total writes before you confirm. The screenshots use sample data.", "打开「硬盘测试」，测量顺序读写速度、随机读写性能和延迟。确认前可核对目标磁盘与累计写入量。截图使用示例数据。")}</p>
	${examples(t, entries)}
	<p class="storage-note">${t("Random and latency tests fill a temporary file, overwrite each block once, then read it back and verify the contents. A 4 MiB test writes 8 MiB in total.", "随机读写和延迟测试会先写满临时文件，再覆盖每个数据块一次，最后回读校验。选择 4 MiB 的测试文件，累计写入 8 MiB。")}</p>
	</div></section>`;
}

function terminal(t: Translate) {
	const commands = [
		["makkuro --inspect cables", t("Connected cables", "已连接的线缆")],
		["makkuro --inspect ports --json", t("All ports as JSON", "所有端口的 JSON")],
		["makkuro --live --metrics cpu,memory --count 3", t("Three live samples", "连续采样三次")],
	];
	return `<section class="wrap split terminal">
	<div><h2>${t("Inspect from Terminal", "用终端检查连接")}</h2>
	<p>${t("The bundled CLI reads the same hardware as the app. Add it to your PATH to check an active cable or pipe a snapshot into a script.", "随附的命令行工具和应用读取同一组硬件数据。将它加入 PATH，即可检查活动线缆，或把快照交给脚本处理。")}</p></div>
	<div class="commands">${commands.map(([cmd, caption]) => `<div><span>${caption}</span><div class="command"><code>${cmd}</code><button aria-label="${t("Copy", "复制")} ${cmd}">${icon("copy")}</button></div></div>`).join("")}
	<span id="copied" role="status"></span></div></section>`;
}

function compare(t: Translate) {
	const comparisons = [
		[
			"WhatCable",
			"https://www.whatcable.uk/",
			t(
				"Cable history and live power meters are Pro features.",
				"线缆历史和实时功率表属于 Pro 功能。",
			),
			t(
				"Save cable profiles, compare past connections and plot power over time for free.",
				"免费保存线缆档案，对比历次连接，查看实时功率曲线。",
			),
		],
		[
			"WhatPort",
			"https://www.whatport.app/",
			t(
				"WhatPort Pro includes Flight Recorder, the device tree and session exports.",
				"WhatPort Pro 包含飞行记录器、设备树和会话导出。",
			),
			t(
				"Trace a dock through the USB tree. Record a disconnect, replay it and export the session as CSV or JSON for free.",
				"沿 USB 设备树追踪扩展坞，免费记录断连、回放现场并导出 CSV 或 JSON。",
			),
		],
		[
			"Stats",
			"https://github.com/exelban/stats",
			t(
				"An open-source menu bar monitor for CPU, GPU, memory, disks and sensors.",
				"开源的菜单栏监视器，覆盖 CPU、GPU、内存、磁盘和传感器。",
			),
			t(
				"Track system load alongside USB-PD contracts, per-lane link details and external drive test results in one app.",
				"在同一款应用里查看系统负载、USB-PD 合约、链路通道信息和外置磁盘实测结果。",
			),
		],
	];
	return `<section class="band wide" id="compare"><div class="wrap">
	<h2>${t("Every feature is open source.", "所有功能，全部开源。")}</h2>
	<p class="intro">${t("The Mac app, command-line tools and community service share one AGPL‑3.0 license. Every feature is free, including recording, diagnostics and export.", "Mac 应用、命令行工具和社区服务均采用 AGPL‑3.0 协议。包括录制、诊断和导出在内的所有功能均免费。")}</p>
	<a class="text-link" href="${repo}">${icon("code")}${t("Explore the source on GitHub", "在 GitHub 上查看源码")}</a>
	<div class="comparison">
	<div class="headings"><span>${t("Other Mac utilities", "其他 Mac 工具")}</span><span>MakkuroScope</span></div>
	${comparisons.map(([title, url, other, ours]) => `<article><div><h3><a href="${url}">${title}</a></h3><p>${other}</p></div><div><strong>MakkuroScope</strong><p>${ours}</p></div></article>`).join("")}
	</div></div></section>`;
}

function pet(t: Translate) {
	// Original lines from the two Kotodama Makkuro catalogs.
	const lines = [
		t(
			"The little white mascot offered me a contract. I checked the watts first.",
			"白色小动物递来一份契约。我先看了看是多少瓦。",
		),
		t(
			"I remember every cable’s name. You called three of them “the black one.”",
			"每根线的名字我都记得。你给其中三根起名叫「那根黑的」。",
		),
		t(
			"The wind rises. Someone opened a hundred browser tabs.",
			"起风了。有人开了一百个浏览器标签页。",
		),
		t(
			"A Rathalos Ruby or a tidy cable drawer. Which drop rate is lower?",
			"火龙红玉和整齐的线材抽屉，哪个掉率更低？",
		),
		t(
			"One dango per USB device. By dessert, we’d drawn the whole family tree.",
			"每个 USB 设备分一颗团子。甜点还没吃，大家族的谱就排好了。",
		),
		t(
			"Genji needs healing. My Mac needs charging. The support queue is getting long.",
			"源氏要奶，Mac 要电。辅助位今天有点忙。",
		),
		t(
			"The deeper I scroll, the stranger the relics. This one says FireWire.",
			"越往下滚，遗物越古怪。这件上面写着 FireWire。",
		),
		t(
			"Cirno gave my nine-port hub a perfect score. I should have seen that coming.",
			"琪露诺给九口集线器打了满分。这个结果毫无悬念。",
		),
	];
	return `<section class="wrap split section" id="pet"><div>
	<h2>${t("Meet Makkuro", "认识小煤球 Makkuro")}</h2>
	<p>${t("An optional desktop pet keeps up to six live readings in view. Makkuro reacts when you plug in, record a session or inspect a port. Pick a built-in companion or import your own.", "打开桌宠，最多可常驻显示六项实时读数。充电、录制或检查端口时，Makkuro 会跟着变换表情。你也可以换用其他内置角色，或导入自己的桌宠。")}</p>
	<button class="text-link" id="another">${icon("issue")}${t("Another line", "再来一句")}</button></div>
	<div class="companion"><button id="companion" aria-label="${t("Ask Makkuro for another line", "让 Makkuro 再说一句")}"><img alt="${t("Makkuro showing sample charging and system power readings", "Makkuro 桌宠展示充电与系统功率示例")}" src="/screens/companion.png" width="200" height="182" loading="lazy"></button>
	<div class="bubble" aria-live="polite">${lines.map((line, i) => `<span ${i ? "hidden" : ""}>${line}</span>`).join("")}</div></div></section>`;
}

export function homepage(t: Translate) {
	const download = `<a class="ts-button" href="${downloadUrl}">${icon("download")}${t("Download for Mac", "下载 Mac 版")}</a>`;
	return `<div class="opening"><section class="wrap hero">
	<div class="pitch">
	<a class="release-link" href="#storage"><strong>v${version}</strong>${t("SD cards, random I/O and latency", "SD 卡、随机读写与延迟测试")}${icon("right")}</a>
	<h1>${t("Inspect your<br><em>USB‑C cables.</em>", "看懂你的<br><em>USB-C 线缆</em>")}</h1>
	<p>${t("Check USB-PD charging and negotiated USB4 or Thunderbolt speeds on your Mac. Free and fully open source.", "在 Mac 上查看 USB-PD 充电档位、实测功率和 USB4、雷雳链路速率。全部功能免费开源。")}</p>
	<div class="actions">${download}<a href="${repo}" class="secondary">${icon("code")}GitHub</a></div>
	<small>macOS 14+ <span>·</span> Apple silicon <span>·</span> <a href="#install">${t("Install guide", "安装说明")}</a></small>
	</div>
	<div class="stage">${traces}
	<div class="product">
	${shot(t, "overview", t("MakkuroScope overview with sample USB-C connections, battery charging, DC input, CPU and GPU", "MakkuroScope 总览，展示模拟 USB-C 连接、充电功率、直流输入、CPU 与 GPU 读数"))}
	<a class="scout" href="#pet" aria-label="${t("Meet Makkuro", "认识 Makkuro")}">
	<img src="${scout}" alt=""><img src="${inspecting}" alt=""><img src="${resting}" alt="">
	</a></div>
	${cable}</div>
	</section></div>
	${usage(t)}
	${inspector(t)}
	${storage(t)}
	${terminal(t)}
	${compare(t)}
	${pet(t)}
	<section id="install" class="wrap split install">
	<div><h2>${t("Get MakkuroScope", "下载 MakkuroScope")} ${version}</h2>
	<p>${t("Choose the latest DMG on GitHub. Open it and drag MakkuroScope to Applications. The optional CLI is in Command Line Tools.", "在 GitHub 最新发布页选择 DMG。打开后将 MakkuroScope 拖入「应用程序」，命令行工具位于 Command Line Tools 文件夹。")} <a href="${releaseNotes}">${t("Release notes", "更新说明")}</a></p>
	<div class="actions">${download}<a href="${repo}${t("#build-and-run", "/blob/main/README.zh-CN.md#构建与运行")}">${t("Build from source", "从源码构建")}</a></div></div>
	<div class="answers">
	<details open><summary>${t("Will it run on my Mac?", "支持哪些 Mac？")}</summary><p>${t("The download targets Apple silicon and macOS 14 or later. This DMG is signed with Apple Development and has not been notarized.", "下载版适用于搭载 Apple 芯片且运行 macOS 14 或更高版本的 Mac。DMG 已使用 Apple Development 证书签名，未经 Apple 公证。")} <a href="${repo}${t("#gatekeeper", "/blob/main/README.zh-CN.md#gatekeeper")}">${t("Gatekeeper instructions", "手动放行说明")}</a></p></details>
	<details><summary>${t("What stays on my Mac?", "哪些数据保留在本机？")}</summary><p>${t("Monitoring works offline. Recordings, labels and process lists stay local. Interface contributions and usage reporting each require your permission. You review and approve every diagnostic upload.", "日常监控离线运行，录制、标签和进程列表保留在本机。接口共享与使用统计分别授权，诊断报告每次都需预览并确认。")} <a href="${repo}${t("#community-and-privacy", "/blob/main/README.zh-CN.md#社区与隐私")}">${t("Privacy details", "隐私说明")}</a></p></details>
	<details><summary>${t("Where can I ask a question?", "在哪里提问或报告问题？")}</summary><p>${t("Describe the connection path and what you expected. Keep private reports, serial numbers and raw logs out of public issues.", "请说明连接方式和预期结果，避免在公开 Issue 中粘贴私有报告、序列号或原始日志。")}</p><a class="text-link" href="${repo}/issues/new">${t("Open a GitHub issue", "新建 GitHub Issue")}</a></details>
	</div></section>
	<section class="wrap community" id="community">
	<div><h2>${icon("lock")}${t("Hardware diagnostics", "硬件诊断")}</h2>
	<p>${t("Browse anonymized interface and compatibility summaries. Only the developer can review complete submissions in the backend.", "浏览接口变化和兼容性的脱敏汇总。完整诊断报告仅供开发者在后台查阅。")}</p></div>
	<a class="secondary" href="${t("/diagnostics", "/zh/diagnostics")}">${t("View summaries", "查看汇总")}${icon("right")}</a></section>
	<dialog aria-labelledby="viewer-label">
	<div class="viewer-head"><span id="viewer-label"></span><button aria-label="${t("Close", "关闭")}" id="close" autofocus>${icon("close")}</button></div>
	<div class="zoom" tabindex="0"><img alt=""></div>
	<div class="viewer-nav"><button id="prev" aria-label="${t("Previous", "上一张")}">${icon("left")}</button><span aria-live="polite"></span><button id="next" aria-label="${t("Next", "下一张")}">${icon("right")}</button></div>
	</dialog>`;
}
