// SPDX-License-Identifier: AGPL-3.0-only
import rollingDDL from "../migrations/0004_rolling_usage.sql?raw";
import { env, exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";
import ddl from "../migrations/0001_hikaridama.sql?raw";
import dailyDDL from "../migrations/0002_daily.sql?raw";
import interfaceDDL from "../migrations/0003_interfaces.sql?raw";
import { publish } from "../src/publication.ts";

const origin = "https://example.com";
const id = "ab".repeat(16);
const key = "bc".repeat(32);
const path = "/v1/reports/" + id;
const month = new Date().toISOString().slice(0, 7);
const report = {
	schema: 1,
	source: "session",
	environmentSource: "recorded",
	contribute: true,
	model: "Mac16,1",
	osVersion: "15.5",
	appVersion: "0.1.0",
	sampleCount: 3,
	durationSeconds: 10,
	ports: [{ index: 1, connected: true, cableType: "active", protocols: ["USB4"], faults: [] }],
	devices: [{ index: 1, vendorID: 33, productID: 55, portIndex: 1 }],
	metrics: [{ code: "batteryPower", unit: "W", min: 0, max: 1, mean: 0.5, samples: 3 }],
	events: [{ code: "power.contract", count: 18 }],
	diagnoses: [{ category: "power", confidence: "high", count: 6 }],
};
const empty = [0, 0, 0, 0, 0, 0, 0];
const usage = {
	schema: 1,
	month,
	requestID: id,
	model: "Mac16,1",
	osVersion: "15.5",
	appVersion: "0.1.0",
	bins: {
		charging: [1, 0, 0, 0, 0, 0, 0],
		link: empty,
		throughput: empty,
		adapter: empty,
		contract: empty,
	},
};
function call(method: string, route: string, body?: unknown, token?: string) {
	const headers = new Headers({ "Content-Type": "application/json" });
	if (token) {
		headers.set("Authorization", "Bearer " + token);
	}
	return exports.default.fetch(origin + route, {
		method,
		headers,
		body: body === undefined ? undefined : JSON.stringify(body),
	});
}
async function initialize() {
	await env.DB.exec(
		[ddl, dailyDDL, interfaceDDL, rollingDDL]
			.join("\n")
			.split("\n")
			.filter((l) => l.startsWith("CREATE "))
			.map((l) =>
				l
					.replace("CREATE TABLE ", "CREATE TABLE IF NOT EXISTS ")
					.replace("CREATE INDEX ", "CREATE INDEX IF NOT EXISTS "),
			)
			.join("\n"),
	);
	await env.DB.exec(
		"DELETE FROM reports; DELETE FROM usage_totals; DELETE FROM usage_receipts; DELETE FROM published; DELETE FROM usage_v2_receipts; DELETE FROM usage_period_totals; DELETE FROM usage_activity; DELETE FROM usage_daily_bins; DELETE FROM interface_receipts; DELETE FROM interface_totals;",
	);
}
it("rejects extra attributes, units and arbitrary identifiers", async () => {
	for (const body of [
		{ ...report, serialNumber: "blocked" },
		{ ...report, ports: [{ index: 1, faults: [], path: "blocked" }] },
		{ ...report, devices: [{ index: 1, portIndex: 3 }] },
		{ ...report, build: "unrestricted text" },
		{
			...report,
			metrics: [{ code: "batteryPower", unit: "Gb/s", min: 0, max: 1, mean: 0.5, samples: 1 }],
		},
	]) {
		expect((await call("PUT", path, body, key)).status).toBe(400);
	}
	expect((await call("PUT", path, { ...report, extra: "x".repeat(33_000) }, key)).status).toBe(413);
	expect((await call("POST", "/v1/usage", { ...usage, ip: "blocked" })).status).toBe(400);
	expect(
		(await call("POST", "/v1/usage", { ...usage, bins: { ...usage.bins, link: [-1] } })).status,
	).toBe(400);
	expect((await call("POST", "/v1/maintenance")).ok).toBe(false);
});
it("requires owner and separate share credentials, verifies consent, revokes and expires", async () => {
	await initialize();
	expect((await call("PUT", path, report)).status).toBe(401);
	expect((await call("PUT", path, report, key)).status).toBe(201);
	expect((await call("PUT", path, report, key)).status).toBe(201);
	expect((await call("DELETE", path, undefined, "00".repeat(32))).ok).toBe(false);
	expect((await call("GET", "/v1/community")).status).toBe(200);
	expect(await (await call("GET", "/v1/community")).json()).toMatchObject({ items: [] });
	await env.DB.exec("UPDATE reports SET review='compatible' WHERE consent=1");
	expect(await (await call("GET", "/v1/community")).json()).toMatchObject({
		coverage: { reports: 0, models: 0 },
		items: [],
	});
	const grant = await (
		await call("PUT", path + "/link", { hours: 1 }, key)
	).json<{ url: string }>();
	const token = new URL(grant.url).hash.slice(1).split(".")[1];
	expect(token).not.toBe(key);
	const shared = "/v1/shared/" + id;
	const result = await call("GET", shared, undefined, token);
	expect(result.status).toBe(200);
	expect(result.headers.get("Cache-Control")).toBe("no-store");
	expect(result.headers.get("X-Robots-Tag")).toContain("noindex");
	expect(await result.json()).toEqual({
		summary: { protocols: ["USB4"], cableTypes: ["active"], findings: ["power"] },
		expiresAt: expect.any(String),
	});
	expect((await call("GET", shared)).status).toBe(401);
	expect((await call("GET", path, undefined, key)).status).toBe(405);
	const payload = await env.DB.prepare("SELECT payload FROM reports WHERE id=?")
		.bind(id)
		.first<string>("payload");
	expect(JSON.parse(payload ?? "null")).toEqual(report);
	expect((await call("GET", shared, undefined, key)).status).toBe(404);
	expect((await call("DELETE", path + "/link", undefined, key)).status).toBe(204);
	expect((await call("GET", shared, undefined, token)).status).toBe(404);
	expect((await call("DELETE", path, undefined, key)).status).toBe(204);
	expect((await call("DELETE", path, undefined, key)).status).toBe(204);
	await call("PUT", path, { ...report, contribute: false }, key);
	await env.DB.exec("UPDATE reports SET expires=0");
	await publish(env.DB);
	expect(await env.DB.prepare("SELECT COUNT(*) AS n FROM reports").first("n")).toBe(0);
});
const catalog = async () => (await call("GET", "/v1/community")).json();
it("publishes only grouped, reviewed protocol and cable results for unexpired contributions", async () => {
	await initialize();
	const emptyCatalog = { coverage: { reports: 0, models: 0 }, items: [], verification: "reviewed" };

	for (let n = 1; n <= 6; n++) {
		const body = {
			...report,
			contribute: n !== 6,
			osVersion: "15." + n,
			ports: [...report.ports, { ...report.ports[0], index: 2 }],
		};
		expect((await call("PUT", "/v1/reports/" + String(n).repeat(32), body, key)).status).toBe(201);
	}
	await env.DB.exec("UPDATE reports SET review='compatible' WHERE consent=1 AND id NOT LIKE '5%'");
	expect(await catalog()).toEqual(emptyCatalog);
	await env.DB.exec("UPDATE reports SET review='rejected' WHERE id LIKE '5%'");
	expect(await catalog()).toEqual(emptyCatalog);
	await env.DB.exec("UPDATE reports SET review='compatible' WHERE id LIKE '5%'");
	const group = { model: "Mac16,1", osVersion: "15", reports: 5, status: "compatible" };
	expect(await catalog()).toEqual({
		coverage: { reports: 5, models: 1 },
		verification: "reviewed",
		items: [
			{ ...group, category: "cable", label: "active" },
			{ ...group, category: "port", label: "USB4" },
		],
	});
	await env.DB.exec("UPDATE reports SET expires=0 WHERE id LIKE '5%'");
	expect(await catalog()).toEqual(emptyCatalog);
});
it("serves crawlable localized product pages, keeping data and report pages out of search", async () => {
	const service = "https://makkuroscope.app";
	for (const [route, lang] of [
		["/", "en"],
		["/zh", "zh-Hans"],
	]) {
		const response = await call("GET", route);
		const html = await response.text();
		expect(response.status).toBe(200);
		expect(response.headers.has("X-Robots-Tag")).toBe(false);
		expect(html).toContain('<html lang="' + lang + '">');
		expect(html).toContain('<link rel="canonical" href="' + service + route + '">');
		expect(html).toContain('hreflang="zh-Hans" href="' + service + '/zh"');
		expect(html).toContain('hreflang="en" href="' + service + '/"');
		const metadata = /type="application\/ld\+json">([^<]+)<\/script>/.exec(html);
		const releases = "https://github.com/KohakuKirisame/MakkuroScope/releases";
		const storageShots = ["sdxc", "random", "latency"];
		expect(JSON.parse(metadata?.[1] ?? "null")).toMatchObject({
			"@type": "SoftwareApplication",
			softwareVersion: "1.0.4",
			releaseNotes: releases + "/tag/v1.0.4",
			downloadUrl: releases + "/latest",
			screenshot: expect.arrayContaining(
				storageShots.map((name) => service + "/screens/" + name + ".png"),
			),
			isAccessibleForFree: true,
			url: service + route,
		});
		expect(html.match(/class="ts-button" href="[^"]+"/g)).toEqual([
			'class="ts-button" href="' + releases + '/latest"',
			'class="ts-button" href="' + releases + '/latest"',
		]);
		expect(html).toContain('href="' + releases + '/tag/v1.0.4"');
		expect(html).toContain(
			lang === "en" ? "Test SD cards and external drives" : "测试 SD 卡和外置硬盘",
		);
		expect(html).toContain('href="#storage"');
		for (const name of storageShots) {
			expect(html).toContain('aria-controls="note-' + name + " view-" + name + '"');
			expect(html).toContain('src="/screens/' + name + '.png"');
		}
		expect(html).toContain('href="https://github.com/KohakuKirisame/MakkuroScope/issues/new"');
		expect(html.indexOf('id="usage"')).toBeGreaterThan(0);
		expect(html.indexOf('id="usage"')).toBeLessThan(html.indexOf('id="inspect"'));
		expect(html).toContain('href="/v3/statistics"');
		const csp = response.headers.get("Content-Security-Policy");
		expect(csp).toContain("img-src 'self'");
		for (const match of html.matchAll(/<script nonce="([^"]+)"/g)) {
			expect(csp).toContain("'nonce-" + match[1] + "'");
		}
		expect((await call("HEAD", route)).status).toBe(200);
	}
	for (const route of ["/diagnostics", "/zh/diagnostics", "/share", "/v1/health"]) {
		const response = await call("GET", route);
		expect(response.headers.get("X-Robots-Tag")).toContain("noindex");
		expect(response.headers.get("Referrer-Policy")).toBe("no-referrer");
		expect(await response.text()).not.toContain("complete shared JSON");
	}
	expect((await call("GET", "/admin")).status).toBe(404);
});
it("publishes the first installation and individual buckets, keeping IDs private", async () => {
	await initialize();
	expect(await (await call("GET", "/v2/statistics")).json()).toEqual({
		generatedAt: null,
		threshold: 1,
		months: [],
		weeks: [],
	});
	expect(await (await call("GET", "/v2/interfaces")).json()).toMatchObject({
		threshold: 5,
		items: [],
	});
	for (let n = 0; n < 3; n++) {
		expect((await call("POST", "/v1/usage", usage)).status).toBe(200);
	}
	const first = await publish(env.DB);
	expect(first.months).toMatchObject([{ month, installations: 1 }]);
	expect(first.weeks).toEqual([]);
	expect(first.months[0].groups[3]).toMatchObject({
		valid: 1,
		suppressed: false,
		items: [{ label: "0–<5 W", count: 1, percent: 100 }],
	});
	for (let n = 1; n < 6; n++) {
		await call("POST", "/v1/usage", {
			...usage,
			requestID: String(n).repeat(32),
			model: n === 5 ? "Mac15,3" : "Mac16,1",
		});
	}
	const published = await publish(env.DB);
	expect(published.months[0].installations).toBe(6);
	expect(published.months[0].groups[0]).toMatchObject({
		valid: 6,
		suppressed: false,
		items: [
			{ label: "Mac16,1", count: 5, percent: 83.33 },
			{ label: "Mac15,3", count: 1, percent: 16.67 },
		],
	});
	expect(published.months[0].groups[3].items[0].count).toBe(6);
	const text = await (await call("GET", "/v2/statistics")).text();
	expect(JSON.parse(text)).toEqual(published);
	for (const secret of [id, "requestID", "request_digest"]) {
		expect(text).not.toContain(secret);
	}
	const legacy = await (await call("GET", "/v1/statistics")).text();
	expect(legacy).toContain("Mac16,1");
	expect(legacy).not.toContain("Mac15,3");
	expect(await env.DB.prepare("SELECT COUNT(*) FROM reports").first("COUNT(*)")).toBe(0);
});

it("accepts only scoped interface presence, deduplicates installs and separates missing from unavailable", async () => {
	await initialize();
	const { publishInterfaces } = await import("../src/interfaces.ts");
	const path = "/v2/interfaces";
	const base = {
		schema: 1,
		probeSet: 1,
		model: "Mac16,1",
		osVersion: "15.9.0",
		requestID: id,
		groups: [{ family: "IOPort", keys: ["2", "6"] }],
	};
	for (const invalid of [
		{ ...base, path: "/Users/name" },
		{ ...base, groups: [{ family: "AppleSDXCSlot", keys: ["Serial Number"] }] },
		{ ...base, groups: [{ family: "IOPort", keys: ["id-12"] }] },
		{ ...base, groups: [...base.groups, ...base.groups] },
	]) {
		expect((await call("POST", path, invalid)).status).toBe(400);
	}
	for (let index = 0; index < 5; index++) {
		const requestID = index.toString().repeat(32);
		for (const body of [
			{ ...base, requestID },
			{
				...base,
				requestID,
				osVersion: "15.10.0",
				groups: [{ family: "IOPort", keys: ["2", "11", "88"] }],
			},
			{
				...base,
				requestID,
				osVersion: "15.11.0",
				groups: [{ family: "AppleSDXCSlot", keys: ["Card Present"] }],
			},
		]) {
			expect((await call("POST", path, body)).status).toBe(200);
		}
		if (index === 3) {
			expect((await call("POST", path, { ...base, requestID })).status).toBe(200);
			expect((await publishInterfaces(env.DB)).items).toEqual([]);
		}
	}
	const data = await publishInterfaces(env.DB);
	expect(data.items).toHaveLength(3);
	expect(data.items).toContainEqual(
		expect.objectContaining({
			kind: "missing",
			interface: "IOPort · HDMI",
			previousVersion: "15.9.0",
			previousEligible: 5,
			observed: 0,
			eligible: 5,
		}),
	);
	expect(data.items).toContainEqual(
		expect.objectContaining({ kind: "new", interface: "IOPort · SD card", observed: 5 }),
	);
	expect(data.items).toContainEqual(
		expect.objectContaining({ kind: "unrecognized", interface: "IOPort · type 88", observed: 5 }),
	);
	const response = await (await call("GET", path)).text();
	expect(response).toContain("unrecognized");
	expect(response).not.toContain("requestID");
	expect(response).not.toContain("15.11.0");
});
