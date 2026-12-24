// SPDX-License-Identifier: AGPL-3.0-only
import rollingDDL from "../migrations/0004_rolling_usage.sql?raw";
import { env, exports } from "cloudflare:workers";
import { afterEach, beforeEach, expect, it, vi } from "vite-plus/test";
import legacy from "../migrations/0001_hikaridama.sql?raw";
import daily from "../migrations/0002_daily.sql?raw";
import type { rollingStatistics } from "../src/rolling.ts";
import { recordDailyUsage } from "../src/daily.ts";
import { publish, recordUsage } from "../src/publication.ts";

const empty = [0, 0, 0, 0, 0, 0, 0];
function token(i: number) {
	return i.toString(16).padStart(32, "0");
}
function usage(day: string, install = 1) {
	return {
		schema: 2,
		day,
		requestID: token(Number(day.replaceAll("-", "")) * 100 + install),
		weekID: token(100 + install),
		monthID: token(200 + install),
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
}

beforeEach(async () => {
	await env.DB.exec(
		[legacy, daily, rollingDDL]
			.join("\n")
			.split("\n")
			.filter((line) => line.startsWith("CREATE "))
			.map((line) =>
				line
					.replace("CREATE TABLE ", "CREATE TABLE IF NOT EXISTS ")
					.replace("CREATE INDEX ", "CREATE INDEX IF NOT EXISTS "),
			)
			.join("\n"),
	);
	await env.DB.exec(
		"DELETE FROM usage_period_totals; DELETE FROM usage_activity; DELETE FROM usage_daily_bins; DELETE FROM usage_v2_receipts;",
	);
});

afterEach(() => {
	vi.useRealTimers();
});

function offset(days: number) {
	return new Date(Date.now() + days * 86_400_000).toISOString().slice(0, 10);
}
async function post(body: unknown) {
	const response = await exports.default.fetch("https://example.com/v2/usage", {
		method: "POST",
		headers: { "Content-Type": "application/json" },
		body: JSON.stringify(body),
	});
	return response.status;
}
function oldest() {
	return env.DB.prepare("SELECT MIN(valid_through) AS d FROM usage_v2_receipts").first("d");
}

it("accepts only strict daily payloads from the inclusive 35-day UTC window", async () => {
	const data = usage(offset(0));
	for (const change of [
		{ schema: 1 },
		{ day: "2025-02-29" },
		{ month: "2025-01" },
		{ serial: "blocked" },
		{ weekID: data.monthID },
		{ requestID: data.weekID },
		{ monthID: data.requestID },
		{ requestID: "AB".repeat(16) },
		{ weekID: token(0).slice(1) },
		{ monthID: null },
		{ model: "custom text" },
		{ osVersion: "development" },
		{ bins: { ...data.bins, charging: [-1, 0, 0, 0, 0, 0, 0] } },
		{ bins: { ...data.bins, link: [1] } },
		{ bins: { ...data.bins, extra: empty } },
	]) {
		expect(await post({ ...data, ...change })).toBe(400);
	}
	expect(await post(usage(offset(-36)))).toBe(422);
	expect(await post(usage(offset(1)))).toBe(422);
	expect(await post(usage(offset(-35)))).toBe(200);
	expect(await post(data)).toBe(200);
});

it("deduplicates retries by any daily ID and counts distinct installations in each bucket", async () => {
	vi.setSystemTime(new Date("2025-01-05T23:59:59Z"));
	const initial = usage("2025-01-01");
	initial.bins.charging = [2, 1, 0, 0, 0, 0, 0];
	await Promise.all([recordDailyUsage(env.DB, initial), recordDailyUsage(env.DB, initial)]);
	for (const key of ["requestID", "weekID", "monthID"] as const) {
		await recordDailyUsage(env.DB, { ...usage(initial.day, 99), [key]: initial[key] });
	}
	for (const day of ["02", "03", "04", "05"]) {
		await recordDailyUsage(env.DB, {
			...usage("2025-01-" + day),
			model: "Mac15,3",
			osVersion: "15.6",
			appVersion: "0.2.0",
			bins: { ...initial.bins, adapter: [0, 1, 0, 0, 0, 0, 0] },
		});
	}
	const single = await publish(env.DB);
	expect(single.threshold).toBe(1);
	for (const period of [single.months[0], single.weeks[0]]) {
		expect(period.installations).toBe(1);
		expect(period.groups.slice(0, 3)).toMatchObject(
			["Mac16,1", "15.5", "0.1.0"].map((label) => ({
				valid: 1,
				suppressed: false,
				items: [{ label, count: 1, percent: 100 }],
			})),
		);
		expect(period.groups.find((g) => g.id === "charging")).toMatchObject({
			valid: 15,
			suppressed: false,
			items: [
				{ count: 10, percent: 66.67 },
				{ count: 5, percent: 33.33 },
			],
		});
	}
	expect(await (await exports.default.fetch("https://example.com/v2/statistics")).json()).toEqual(
		single,
	);
	expect(
		await (await exports.default.fetch("https://example.com/v1/statistics")).json(),
	).toMatchObject({
		threshold: 5,
		months: [],
		weeks: [],
	});
	for (let i = 2; i <= 5; i++) {
		const item = usage(initial.day, i);
		item.bins.adapter = [0, 1, 0, 0, 0, 0, 0];
		await recordDailyUsage(env.DB, item);
	}
	const summary = await publish(env.DB);
	expect(summary.months).toMatchObject([{ month: "2025-01", installations: 5 }]);
	expect(summary.weeks).toMatchObject([{ week: "2024-12-30", installations: 5 }]);
	for (const { groups } of [summary.months[0], summary.weeks[0]]) {
		expect(groups.slice(0, 3)).toMatchObject(
			["Mac16,1", "15.5", "0.1.0"].map((label) => ({
				valid: 5,
				suppressed: false,
				items: [{ label, count: 5, percent: 100 }],
			})),
		);
		expect(groups.find((g) => g.id === "charging")).toMatchObject({
			basis: "samples",
			valid: 19,
			suppressed: false,
			items: [
				{ label: "0–<5 W", count: 14, percent: 73.68 },
				{ label: "5–<15 W", count: 5, percent: 26.32 },
			],
		});
		expect(groups.find((g) => g.id === "adapter")).toMatchObject({
			valid: 8,
			items: [{ count: 8, percent: 100 }],
		});
	}
	const payload = await (await exports.default.fetch("https://example.com/v2/statistics")).text();
	expect(JSON.parse(payload)).toEqual(summary);
	const receipts = (await env.DB.prepare("SELECT * FROM usage_v2_receipts").all()).results;
	for (const row of receipts) {
		expect(Object.keys(row).sort()).toEqual(["digest", "valid_through"]);
		expect(row.digest).toMatch(/^[a-f0-9]{64}$/);
	}
	for (const id of [initial.requestID, initial.weekID, initial.monthID]) {
		expect(payload + JSON.stringify(receipts)).not.toContain(id);
	}
});

it("rotates weekly and monthly counts independently and preserves legacy months", async () => {
	vi.setSystemTime(new Date("2025-01-06T00:00:00Z"));
	for (let i = 1; i <= 5; i++) {
		await recordDailyUsage(env.DB, { ...usage("2024-12-31", i), monthID: token(300 + i) });
		await recordDailyUsage(env.DB, usage("2025-01-05", i));
		await recordDailyUsage(env.DB, { ...usage("2025-01-06", i), weekID: token(400 + i) });
	}
	const old = {
		schema: 1 as const,
		month: "2025-01",
		requestID: token(500),
		bins: usage("2025-01-01").bins,
	};
	await recordUsage(env.DB, old);
	await recordUsage(env.DB, old);
	const published = await publish(env.DB);
	expect(published.months).toMatchObject([
		{ month: "2025-01", installations: 6 },
		{ month: "2024-12", installations: 5 },
	]);
	expect(published.weeks).toMatchObject([
		{ week: "2025-01-06", installations: 5 },
		{ week: "2024-12-30", installations: 5 },
	]);
	expect(published.weeks.map((week) => week.groups[3].valid)).toEqual([5, 10]);
	expect(published.months.map((month) => month.groups[3].valid)).toEqual([11, 5]);
	vi.setSystemTime(new Date("2025-02-10T00:00:00Z"));
	await publish(env.DB);
	expect(await oldest()).toBe("2025-01-06");
	await recordDailyUsage(env.DB, { ...usage("2025-01-06"), weekID: token(401) });
	vi.setSystemTime(new Date("2025-03-08T00:00:00Z"));
	const retained = await publish(env.DB);
	expect(await oldest()).toBeNull();
	expect(retained.months).toEqual(published.months);
	expect(retained.weeks).toEqual(published.weeks);
});

const installationID = token(123_456);
function snapshot(day: string, initial = false) {
	return { ...usage(day), schema: 3, installationID, initial };
}
async function send(path: string, body: unknown) {
	return exports.default.fetch("https://example.com/v3/usage" + path, {
		method: "POST",
		headers: { "Content-Type": "application/json" },
		body: JSON.stringify(body),
	});
}
async function windows() {
	const r = await exports.default.fetch("https://example.com/v3/statistics");
	expect(r.status).toBe(200);
	const data = await r.json<Awaited<ReturnType<typeof rollingStatistics>>>();
	const text = JSON.stringify(data);
	expect(text).not.toContain(installationID);
	expect(text).not.toContain("requestID");
	expect(text).not.toContain("member");
	return data.windows;
}

it("makes the first snapshot visible before midnight and adds the remainder exactly once", async () => {
	vi.setSystemTime(new Date("2026-03-01T04:00:00Z"));
	const start = snapshot("2026-03-01", true);
	expect(await (await send("/status", { installationID })).json()).toEqual({ reported: false });
	expect((await send("/status", { installationID, serial: "blocked" })).status).toBe(400);
	expect((await send("", { ...start, hardwareUUID: "blocked" })).status).toBe(400);
	expect((await send("", { ...start, installationID: start.monthID })).status).toBe(400);
	expect(await post(start)).toBe(400);
	for (const r of await Promise.all([send("", start), send("", start)])) {
		expect(r.status).toBe(200);
	}
	expect(await (await send("/status", { installationID })).json()).toEqual({ reported: true });
	for (const period of await windows()) {
		expect(period.installations).toBe(1);
		expect(period.groups.find((g) => g.id === "charging")?.valid).toBe(1);
	}
	const end = {
		...start,
		requestID: token(987),
		initial: false,
		bins: { ...start.bins, charging: [0, 2, 0, 0, 0, 0, 0] },
	};
	await send("", end);
	await send("", end);
	await send("", { ...end, requestID: token(899), weekID: token(990), monthID: token(900) });
	for (const period of await windows()) {
		expect(period.installations).toBe(1);
		expect(period.groups.find((g) => g.id === "charging")?.valid).toBe(3);
	}
	const calendar = await publish(env.DB);
	expect(calendar.months[0].installations).toBe(1);
	expect(calendar.months[0].groups[3].valid).toBe(3);
	const members = (await env.DB.prepare("SELECT * FROM usage_activity").all()).results;
	expect(new Set(members.map((m) => m.member)).size).toBe(4);
	expect(JSON.stringify(members)).not.toContain(installationID);
	expect(
		JSON.stringify((await env.DB.prepare("SELECT * FROM usage_daily_bins").all()).results),
	).not.toContain("member");
});

it("deduplicates across calendar boundaries and ages out days 8 and 31 without waiting for publication", async () => {
	vi.setSystemTime(new Date("2026-03-02T00:01:00Z"));
	const recent = {
		...snapshot("2026-03-02"),
		weekID: token(709),
		monthID: token(710),
		osVersion: "26.2",
	};
	for (const item of [
		recent,
		snapshot("2026-02-24"),
		snapshot("2026-02-23"),
		snapshot("2026-02-01"),
		snapshot("2026-01-31"),
	]) {
		expect((await send("", item)).status).toBe(200);
	}
	const [week, month] = await windows();
	expect(week).toMatchObject({
		days: 7,
		from: "2026-02-24",
		through: "2026-03-02",
		installations: 1,
	});
	expect(month).toMatchObject({
		days: 30,
		from: "2026-02-01",
		through: "2026-03-02",
		installations: 1,
	});
	expect(week.groups[3].valid).toBe(2);
	expect(month.groups[3].valid).toBe(4);
	expect(month.groups[1].items).toMatchObject([{ label: "26.2", count: 1 }]);
	vi.setSystemTime(new Date("2026-03-09T00:00:00Z"));
	expect((await windows()).map((p) => p.installations)).toEqual([0, 1]);
	vi.setSystemTime(new Date("2026-04-01T00:00:00Z"));
	expect((await windows()).map((p) => p.installations)).toEqual([0, 0]);
	expect(await (await send("/status", { installationID })).json()).toEqual({ reported: false });
	await publish(env.DB);
	expect(await env.DB.prepare("SELECT COUNT(*) AS n FROM usage_activity").first("n")).toBe(0);
	expect(await env.DB.prepare("SELECT COUNT(*) AS n FROM usage_daily_bins").first("n")).toBe(0);
});

it("includes old clients in rolling windows and counts only active installations", async () => {
	vi.setSystemTime(new Date("2026-03-17T00:01:00Z"));
	await post(usage("2026-03-10"));
	await post(usage("2026-03-15"));
	await post(usage("2026-03-09", 2));
	expect((await windows()).map((p) => p.installations)).toEqual([1, 2]);
});

it("keeps a clean install's exact version through ingestion and both public windows", async () => {
	vi.setSystemTime(new Date("2026-03-16T19:00:00Z"));
	const start = { ...snapshot("2026-03-16", true), appVersion: "1.0.1" };
	const version = { installationID, appVersion: start.appVersion };
	expect(await (await send("/version", version)).json()).toEqual({ reported: false });
	expect((await windows()).map((p) => p.installations)).toEqual([0, 0]);
	expect(await (await send("", start)).json()).toEqual({ accepted: true, versionConfirmed: true });
	expect(await (await send("", { ...start, appVersion: "0.1.0" })).json()).toEqual({
		accepted: true,
		versionConfirmed: false,
	});
	for (const period of await windows()) {
		expect(period.groups.find((g) => g.id === "appVersion")).toMatchObject({
			valid: 1,
			items: [{ label: "1.0.1", count: 1, percent: 100 }],
		});
	}
});

it("corrects just one installation after a same-day upgrade, preserving its samples, last active day and the other version", async () => {
	vi.setSystemTime(new Date("2026-03-16T19:00:00Z"));
	const start = snapshot("2026-03-16", true);
	const other = {
		...start,
		installationID: token(333),
		requestID: token(334),
		weekID: token(335),
		monthID: token(336),
	};
	for (const payload of [start, other]) {
		expect((await send("", payload)).status).toBe(200);
	}
	const before = await windows();
	expect(before[0].groups[2].items).toEqual([{ label: "0.1.0", count: 2, percent: 100 }]);
	const update = { installationID, appVersion: "1.0.2" };
	expect((await send("/version", { ...update, bins: start.bins })).status).toBe(413);
	for (const body of [
		{ ...update, bins: {} },
		{ ...update, appVersion: "untrusted" },
		{ installationID },
		{ ...update, installationID: "X" },
	]) {
		expect((await send("/version", body)).status).toBe(400);
	}
	for (let n = 0; n < 2; n++) {
		expect(await (await send("/version", update)).json()).toEqual({ reported: true });
	}
	expect(await (await send("", start)).json()).toEqual({ accepted: true, versionConfirmed: false });
	const after = await windows();
	for (const [i, p] of after.entries()) {
		expect(p.installations).toBe(2);
		expect(p.groups[2].items).toEqual([
			{ label: "0.1.0", count: 1, percent: 50 },
			{ label: "1.0.2", count: 1, percent: 50 },
		]);
		expect(p.groups.filter((g) => g.id !== "appVersion")).toEqual(
			before[i].groups.filter((g) => g.id !== "appVersion"),
		);
	}
	vi.setSystemTime(new Date("2026-03-23T00:01:00Z"));
	expect(await (await send("/version", { ...update, appVersion: "1.0.3" })).json()).toEqual({
		reported: true,
	});
	expect((await windows()).map((p) => p.installations)).toEqual([0, 2]);
	vi.setSystemTime(new Date("2026-04-15T00:01:00Z"));
	expect(await (await send("/version", update)).json()).toEqual({ reported: false });
	expect((await windows()).map((p) => p.installations)).toEqual([0, 0]);
});
