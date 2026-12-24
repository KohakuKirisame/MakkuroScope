// SPDX-License-Identifier: AGPL-3.0-only
const byID = (id) => document.getElementById(id);
const t = (en, cn) => (document.documentElement.lang === "zh-Hans" ? cn : en);
function el(tag, parent, text) {
	const node = document.createElement(tag);
	if (text !== undefined) {
		node.textContent = text;
	}
	parent.append(node);
	return node;
}
async function get(path, headers = {}) {
	const response = await fetch(path, {
		headers,
		credentials: "omit",
		cache: "no-store",
		redirect: "error",
	});
	if (!response.ok) {
		throw Error();
	}
	return response.json();
}

async function shared() {
	const fragment = location.hash.slice(1);
	history.replaceState(null, "", "/share");
	if (!/^[a-f0-9]{32}[.][a-f0-9]{64}$/.test(fragment)) {
		throw Error();
	}
	const [id, token] = fragment.split(".");
	const { summary, expiresAt } = await get("/v1/shared/" + id, {
		Authorization: "Bearer " + token,
	});
	const list = byID("summary");
	for (const [label, values] of [
		["Protocols", summary.protocols],
		["Cable types", summary.cableTypes],
		["Finding categories", summary.findings],
	]) {
		el("dt", list, label);
		el("dd", list, values.join(", ") || "None reported");
	}
	byID("share-status").textContent =
		"Link expires " + new Date(expiresAt).toLocaleString() + ". The sender can revoke it earlier.";
}

const names = {
	model: t("Mac models", "Mac 机型"),
	osVersion: t("macOS versions", "macOS 版本"),
	appVersion: t("MakkuroScope versions", "MakkuroScope 版本"),
	charging: t("Battery charging · measured", "电池充电功率 · 实测"),
	link: t("Negotiated link rate", "协商链路速率"),
	throughput: t("Storage throughput · tested", "存储吞吐量 · 实测"),
	adapter: t("Adapter rating · reported", "适配器额定功率 · 标称"),
	contract: t("Selected PD contract", "选中 PD 合约功率"),
};
function distribution(parent, group, limit) {
	const chart = el("figure", parent);
	const partial = limit && group.items.length > limit;
	el("h3", chart, names[group.id] + (partial ? t(" · top three", " · 前三位") : ""));
	if (!group.items.length) {
		el("small", chart, t("No readings for this period.", "本期无有效读数。"));
		return;
	}
	const samples = group.basis === "samples";
	el(
		"small",
		chart,
		group.valid.toLocaleString() +
			(samples
				? t(group.valid === 1 ? " sample" : " samples", " 个样本")
				: t(group.valid === 1 ? " installation" : " installations", " 个安装实例")),
	);
	for (const item of group.items.slice(0, limit)) {
		const row = el("div", chart);
		el("span", row, item.label);
		el("span", row, item.count.toLocaleString() + " · " + item.percent + "%");
		const bar = el("progress", chart);
		bar.setAttribute("aria-label", item.label);
		bar.max = 100;
		bar.value = item.percent;
	}
}
async function usage() {
	const data = await get("/v3/statistics");
	if (data.threshold !== 1) {
		throw Error();
	}
	const weekly = byID("weekly"),
		monthly = byID("monthly");
	function draw() {
		const period = data.windows.find((entry) => entry.days === (weekly.checked ? 7 : 30));
		for (const id of ["groups", "model", "osVersion", "status"]) {
			byID(id).replaceChildren();
		}
		byID("period").textContent = period.from + " – " + period.through + " UTC";
		const status = byID("status");
		if (!period.installations) {
			status.textContent = t("No usage summaries for these dates yet.", "这个时段暂无使用汇总。");
			return;
		}
		el("strong", status, period.installations.toLocaleString());
		el(
			"span",
			status,
			t(
				period.installations === 1 ? "Opt-in installation" : "Opt-in installations",
				"自愿参与的安装实例",
			),
		);
		for (const group of period.groups) {
			if (group.id === "model" || group.id === "osVersion") {
				distribution(byID(group.id), group, 3);
				if (group.items.length <= 3) {
					continue;
				}
			}
			distribution(byID("groups"), group);
		}
	}
	weekly.onchange = monthly.onchange = draw;
	draw();
	byID("updated").textContent = t("As of ", "截至 ") + new Date(data.generatedAt).toLocaleString();
}

function table(id, labels, rows) {
	const region = byID(id);
	region.className = "table";
	region.tabIndex = 0;
	const grid = el("table", region);
	const header = el("tr", el("thead", grid));
	for (const label of labels) {
		el("th", header, label).scope = "col";
	}
	const body = el("tbody", grid);
	for (const values of rows) {
		const row = el("tr", body);
		for (const value of values) {
			el("td", row, value);
		}
	}
}
async function interfaces() {
	const data = await get("/v2/interfaces");
	if (data.threshold !== 5) {
		throw Error();
	}
	const kinds = {
		unrecognized: t("Unknown type", "未知类型"),
		new: t("Newly observed", "新增观测"),
		missing: t("No longer observed", "未再观测到"),
	};
	const visible = (count, total) =>
		total >= data.threshold && (count === 0 || count >= data.threshold) && count <= total;
	const items = data.items.filter(
		(item) =>
			Object.hasOwn(kinds, item.kind) &&
			visible(item.observed, item.eligible) &&
			(item.kind === "unrecognized"
				? item.observed >= 5
				: item.previousVersion && visible(item.previousObserved, item.previousEligible)),
	);
	if (!items.length) {
		byID("interface-status").textContent = t(
			"No interface changes meet the publication criteria yet.",
			"暂无达到公开门槛的接口变化。",
		);
		return;
	}
	table(
		"signals",
		[t("Interface", "接口"), t("Change", "变化"), t("Model", "机型"), "macOS"],
		items.map((item) => [
			item.interface,
			kinds[item.kind],
			item.model,
			[item.previousVersion, item.osVersion].filter(Boolean).join(" → "),
		]),
	);
}
async function compatibility() {
	const data = await get("/v1/community");
	if (data.verification !== "reviewed") {
		throw Error();
	}
	const status = {
		compatible: t("Compatible", "兼容"),
		limited: t("Limited", "受限"),
		incompatible: t("Incompatible", "不兼容"),
	};
	const cables = {
		active: t("Active cable", "主动线缆"),
		passive: t("Passive cable", "被动线缆"),
	};
	const items = data.items.filter(
		(item) =>
			item.reports >= 5 &&
			Object.hasOwn(status, item.status) &&
			["port", "cable"].includes(item.category),
	);
	if (!items.length) {
		byID("catalog-status").textContent = t(
			"No reviewed group meets the publication criteria yet.",
			"暂无达到公开门槛的审核结果。",
		);
		return;
	}
	table(
		"catalog",
		[
			t("Protocol or cable", "协议或线缆"),
			t("Result", "结论"),
			t("Model", "机型"),
			"macOS",
			t("Reports", "报告数"),
		],
		items.map((item) => [
			item.category === "cable" ? cables[item.label] : item.label,
			status[item.status],
			item.model || "—",
			item.osVersion,
			item.reports,
		]),
	);
}

function load(id, run, message) {
	if (byID(id)) {
		run().catch(() => {
			byID(id).textContent = message;
		});
	}
}
load("share-status", shared, "This link is invalid, expired or revoked.");
load("status", usage, t("Statistics are temporarily unavailable.", "暂时无法加载统计。"));
load(
	"interface-status",
	interfaces,
	t("Interface changes are temporarily unavailable.", "暂时无法加载接口变化。"),
);
load(
	"catalog-status",
	compatibility,
	t("Compatibility summaries are temporarily unavailable.", "暂时无法加载兼容性汇总。"),
);
