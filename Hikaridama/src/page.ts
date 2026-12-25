// SPDX-License-Identifier: AGPL-3.0-only
import { discovery } from "./search.ts";
import logo from "../../Resources/AppIcon.svg?url&no-inline";
import { icon } from "./artwork.ts";
import { homepage } from "./home.ts";
import { downloadUrl, repo } from "./release.ts";

export function page(path: string, nonce: string) {
	const home = path === "/" || path === "/zh";
	const share = path === "/share";
	if (!home && !share && path !== "/diagnostics" && path !== "/zh/diagnostics") {
		return;
	}
	const zh = path.startsWith("/zh");
	const t = (en: string, cn: string) => (zh ? cn : en);
	const root = zh ? "/zh" : "/";
	const other = (zh ? "" : "/zh") + (home ? "" : "/diagnostics") || "/";
	const title = home
		? t("Mac USB-C inspector and drive speed test", "Mac 接口、线缆与存储测速")
		: share
			? "Shared diagnostic summary"
			: t("Hardware diagnostics", "硬件诊断");
	const description = t(
		"Check USB-C power and link speeds on your Mac. Inspect SD cards and test external drives for sequential throughput, random IOPS and latency. Free and open source.",
		"查看 Mac 的 USB-C 供电、线缆规格和协商速率。检查 SD 卡，测量外置存储的顺序读写速度、随机 IOPS 和延迟。免费开源。",
	);
	const brand = `<a class="brand" href="${root}" rel="home"><img src="${logo}" width="42" height="42" alt="">MakkuroScope</a>`;
	return `<!doctype html>
<html lang="${t("en", "zh-Hans")}"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>MakkuroScope · ${title}</title>
<meta name="theme-color" content="#081314">
<link rel="icon" type="image/svg+xml" href="${logo}">
${home ? discovery(zh, title, description, nonce) : '<meta name="robots" content="noindex,nofollow">'}
<link rel="preload" as="font" type="font/woff2" crossorigin href="/figtree.woff2">
<link rel="stylesheet" href="/site.css">
${home ? `<script nonce="${nonce}" type="module" src="/home.js"></script>` : ""}
<script nonce="${nonce}" type="module" src="/data.js"></script>
</head>
<body>
<a class="skip" href="#main">${t("Skip to content", "跳至正文")}</a>
<header class="wrap mast">
 ${brand}
 ${
		home
			? `<nav id="nav" aria-label="${t("Sections", "页面导航")}">
 <a href="#inspect">${t("Inspect", "协议检测")}</a>
 <a href="#storage">${t("Storage", "存储测试")}</a>
 <a href="#compare">${t("Compare", "对比")}</a>
 <a href="#pet">${t("Desktop pet", "桌宠")}</a>
 <a href="#usage">${t("Statistics", "使用统计")}</a>
 </nav>`
			: ""
 }
 <div class="tools">
 ${share ? "" : `<a href="${other}" class="language" lang="${t("zh-Hans", "en")}" hreflang="${t("zh-Hans", "en")}">${t("中文", "English")}</a>`}
 <a class="question" href="${repo}/issues/new">${icon("issue")}${t("Ask a question", "提问")}</a>
 ${home ? `<button id="menu" aria-label="${t("Menu", "菜单")}" aria-controls="nav" aria-expanded="false">${icon("menu")}${icon("close")}</button>` : ""}
 </div>
</header>
<main id="main">
${home ? homepage(t) : share ? summary : diagnostics(t, root)}
<noscript><p class="wrap">${t("Enable JavaScript to view interactive examples and community data.", "启用 JavaScript 即可查看交互示例和社区数据。")}</p></noscript>
</main>
<footer><div class="wrap foot">${brand}
<nav aria-label="${t("Project", "项目")}"><a href="${downloadUrl}">${t("Download", "下载")}</a>
<a href="${repo}">GitHub</a><a href="${repo}/issues">Issues</a>
<a href="${repo}/tree/main/Hikaridama">${t("Site source", "网站源码")}</a>
<a href="${repo}/blob/main/LICENSE">AGPL-3.0-only</a></nav></div></footer>
</body></html>`;
}

const summary = `<section class="wrap subpage">
<h1>Diagnostic summary</h1>
<p>Only protocol names, cable types and finding categories appear here. The developer can review the full submission in the private backend.</p>
<p id="share-status" role="status">Opening the link…</p>
<dl id="summary"></dl>
<a class="text-link" href="/">About MakkuroScope</a>
</section>`;

function diagnostics(t: (en: string, zh: string) => string, root: string) {
	return `<div class="wrap subpage">
<a class="text-link" href="${root}#community">${icon("left")}${t("Back to MakkuroScope", "返回 MakkuroScope")}</a>
<h1>${t("Hardware diagnostics", "硬件诊断")}</h1>
<p>${t("This page shows grouped results. Full submissions stay in the developer’s private backend. You can preview a report in the Mac app before sending it.", "这里只展示脱敏汇总，完整报告仅供开发者在后台查阅。发送前可在 Mac 应用中预览报告。")}</p>
<section id="interfaces">
<h2>${t("Interface changes", "接口变化")}</h2>
<p>${t("Each group includes at least five installations of the same Mac model and macOS version. A missing signal can reflect a change in hardware, permissions or driver support.", "每组至少包含五个使用相同机型和 macOS 版本的安装实例。外设、权限或驱动支持的变化都会影响接口的可见性。")}</p>
<p role="status" id="interface-status"></p><div id="signals"></div>
</section>
<section id="compatibility">
<h2>${t("Reviewed compatibility", "已核实的兼容性")}</h2>
<p>${t("Each entry combines at least five reports approved for community use and reviewed by the developer. A report can cover several protocols and cable types.", "每项汇总至少五份经用户同意公开兼容性结论、并由开发者审核的报告。一份报告可包含多个协议和线缆类型。")}</p>
<p role="status" id="catalog-status"></p><div id="catalog"></div>
</section></div>`;
}
