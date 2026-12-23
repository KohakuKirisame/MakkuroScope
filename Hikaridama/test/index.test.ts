// SPDX-License-Identifier: AGPL-3.0-only
import { env, exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";
import ddl from "../migrations/0001_hikaridama.sql?raw";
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
	metrics: [],
	events: [],
	diagnoses: [],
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
		ddl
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
		"DELETE FROM reports; DELETE FROM usage_totals; DELETE FROM usage_receipts; DELETE FROM published;",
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
	const approved = await (await call("GET", "/v1/community")).text();
	expect(approved).toContain("0021:0037");
	expect(approved).not.toContain(id);
	const grant = await (
		await call("PUT", path + "/link", { hours: 1 }, key)
	).json<{ url: string }>();
	const token = new URL(grant.url).hash.slice(1).split(".")[1];
	expect(token).not.toBe(key);
	const shared = "/v1/shared/" + id;
	expect((await call("GET", shared, undefined, token)).status).toBe(200);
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
it("counts each month token once and suppresses small samples", async () => {
	await initialize();
	for (let n = 0; n < 3; n++) {
		expect((await call("POST", "/v1/usage", usage)).status).toBe(200);
	}
	expect((await publish(env.DB)).months).toEqual([]);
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
		suppressed: true,
		items: [{ label: "Mac16,1", count: 5, percent: 83.33 }],
	});
	expect(published.months[0].groups[3].items[0].count).toBe(6);
	const text = await (await call("GET", "/v1/statistics")).text();
	for (const secret of ["Mac15,3", id, "requestID", "request_digest"]) {
		expect(text).not.toContain(secret);
	}
	expect(await env.DB.prepare("SELECT COUNT(*) FROM reports").first("COUNT(*)")).toBe(0);
});
