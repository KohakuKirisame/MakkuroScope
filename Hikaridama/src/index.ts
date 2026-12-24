// SPDX-License-Identifier: AGPL-3.0-only
import { env } from "cloudflare:workers";
import {
	community,
	digest,
	publish,
	randomToken,
	recordUsage,
	usageThreshold,
	legacyUsageThreshold,
	diagnosticThreshold,
} from "./publication.ts";
import {
	HttpError,
	linkSchema,
	receive,
	reportSchema,
	sharedSummary,
	usageSchema,
} from "./schema.ts";
import { page } from "./page.ts";
import { z } from "zod";
import { recordDailyUsage } from "./daily.ts";
import {
	hasActivity,
	rollingStatistics,
	statusSchema,
	syncVersion,
	versionSchema,
} from "./rolling.ts";
import { interfaceSchema, publishInterfaces, recordInterfaces } from "./interfaces.ts";

const common = {
	"Cache-Control": "no-store",
	"X-Content-Type-Options": "nosniff",
	"Referrer-Policy": "no-referrer",
	"X-Frame-Options": "DENY",
	"X-Robots-Tag": "noindex, nofollow",
};
function json(value: unknown, status = 200) {
	return Response.json(value, { status, headers: common });
}
function empty() {
	return new Response(null, { status: 204, headers: common });
}
function expiresAt(s: number) {
	return new Date(s * 1000).toISOString().replace(".000Z", "Z");
}
function credential(req: Request) {
	const match = /^Bearer ([a-f0-9]{64})$/.exec(req.headers.get("authorization") ?? "");
	if (!match) {
		throw new HttpError(401);
	}
	return match[1];
}
async function authorizeMaintenance(req: Request) {
	if (!env.PUBLISH_SECRET) {
		throw new HttpError(503);
	}
	const a = await digest(credential(req)),
		b = await digest(env.PUBLISH_SECRET);
	if (!crypto.subtle.timingSafeEqual(new TextEncoder().encode(a), new TextEncoder().encode(b))) {
		throw new HttpError(403);
	}
}
async function rateLimit(req: Request) {
	// A short-lived, keyed throttle bucket. Never persist or log request headers.
	const source = req.headers.get("cf-connecting-ip");
	if (!source) {
		return;
	}
	const key = await digest([env.PUBLISH_SECRET, Math.floor(Date.now() / 60_000), source].join("/"));
	const limit = req.method === "GET" || req.method === "HEAD" ? env.READ_LIMIT : env.WRITE_LIMIT;
	if (!(await limit.limit({ key })).success) {
		throw new HttpError(429);
	}
}
async function manage(req: Request, id: string, link: boolean) {
	const db = env.DB;
	const owner = await digest("owner/" + id + "/" + credential(req));
	if (req.method === "DELETE") {
		const statement = link
			? "UPDATE reports SET link_digest=NULL,link_until=NULL WHERE id=? AND owner_digest=?"
			: "DELETE FROM reports WHERE id=? AND owner_digest=?";
		const result = await db.prepare(statement).bind(id, owner).run();
		if (
			!result.meta.changes &&
			(await db.prepare("SELECT 1 FROM reports WHERE id=?").bind(id).first())
		) {
			throw new HttpError(403);
		}
		return empty();
	}
	if (req.method !== "PUT") {
		throw new HttpError(405);
	}
	const now = Math.floor(Date.now() / 1000);
	if (link) {
		const { hours } = await receive(req, linkSchema, 128);
		const token = randomToken();
		const key = await digest("share/" + id + "/" + token);
		const row = await db
			.prepare(`UPDATE reports SET link_digest=?,link_until=min(?,expires)
      WHERE id=? AND owner_digest=? AND expires>? RETURNING link_until`)
			.bind(key, now + hours * 3600, id, owner, now)
			.first<{ link_until: number }>();
		if (!row) {
			throw new HttpError(404);
		}
		return json({
			url: new URL(req.url).origin + "/share#" + id + "." + token,
			expiresAt: expiresAt(row.link_until),
		});
	}
	const report = await receive(req, reportSchema, 32_768);
	const payload = JSON.stringify(report);
	const result = await db
		.prepare(`INSERT INTO reports(id,owner_digest,payload,expires,consent) VALUES(?,?,?,?,?)
     ON CONFLICT(id) DO UPDATE SET id=excluded.id WHERE owner_digest=excluded.owner_digest
     AND payload=excluded.payload AND expires>unixepoch() RETURNING expires`)
		.bind(id, owner, payload, now + 90 * 86_400, Number(report.contribute))
		.first<{ expires: number }>();
	if (!result) {
		throw new HttpError(409);
	}
	return json({ id, expiresAt: expiresAt(result.expires) }, 201);
}
async function route(req: Request): Promise<Response> {
	const path = new URL(req.url).pathname;
	if (path === "/v1/health" && req.method === "GET") {
		await env.DB.prepare("SELECT 1 FROM published LIMIT 1").first();
		return json({
			service: "Hikaridama",
			schema: 1,
			dailyUsage: 2,
			statistics: 2,
			rollingUsage: 3,
			interfaceSurvey: 1,
		});
	}
	await rateLimit(req);
	if (req.method === "GET" || req.method === "HEAD") {
		const nonce = randomToken();
		const html = page(path, nonce);
		if (html) {
			const headers = new Headers(common);
			if (path === "/" || path === "/zh") {
				headers.delete("X-Robots-Tag");
			}
			headers.set("Content-Type", "text/html; charset=utf-8");
			headers.set(
				"Content-Security-Policy",
				`default-src 'none'; script-src 'nonce-${nonce}'; style-src 'self'; img-src 'self'; font-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
			);
			return new Response(req.method === "HEAD" ? null : html, { headers });
		}
	}
	if (path === "/v1/maintenance" && req.method === "POST") {
		await authorizeMaintenance(req);
		const interfaces = await publishInterfaces(env.DB);
		return json({ ...(await publish(env.DB)), interfaces });
	}
	if (path === "/v3/statistics" && req.method === "GET") {
		return json(await rollingStatistics(env.DB));
	}
	if (path === "/v3/usage/status" && req.method === "POST") {
		const { installationID } = await receive(req, statusSchema, 128);
		return json({ reported: await hasActivity(env.DB, installationID) });
	}
	if (path === "/v3/usage/version" && req.method === "POST") {
		return json({ reported: await syncVersion(env.DB, await receive(req, versionSchema, 128)) });
	}
	if ((path === "/v2/usage" || path === "/v3/usage") && req.method === "POST") {
		const versionConfirmed = await recordDailyUsage(
			env.DB,
			await receive(req, z.unknown(), 2048),
			path === "/v3/usage" ? 3 : 2,
		);
		return json(path === "/v3/usage" ? { accepted: true, versionConfirmed } : { accepted: true });
	}
	if (path === "/v2/interfaces" && req.method === "POST") {
		await recordInterfaces(env.DB, await receive(req, interfaceSchema, 16_384));
		return json({ accepted: true });
	}
	if (path === "/v1/usage" && req.method === "POST") {
		await recordUsage(env.DB, await receive(req, usageSchema, 2048));
		return json({ accepted: true });
	}
	if (
		(path === "/v1/statistics" || path === "/v2/statistics" || path === "/v2/interfaces") &&
		req.method === "GET"
	) {
		const survey = path === "/v2/interfaces";
		const legacy = path === "/v1/statistics";
		const row = await env.DB.prepare("SELECT payload FROM published WHERE name=?")
			.bind(survey ? "interfaces" : legacy ? "usage" : "usage_v2")
			.first<{
				payload: string;
			}>();
		if (!row) {
			return json(
				survey
					? { generatedAt: null, threshold: diagnosticThreshold, items: [] }
					: {
							generatedAt: null,
							threshold: legacy ? legacyUsageThreshold : usageThreshold,
							months: [],
							weeks: [],
						},
			);
		}
		return new Response(row.payload, {
			headers: { ...common, "Content-Type": "application/json" },
		});
	}
	if (path === "/v1/community" && req.method === "GET") {
		return json(await community(env.DB));
	}
	const owner = /^\/v1\/reports\/([0-9a-f]{32})(\/link)?$/.exec(path);
	if (owner) {
		return manage(req, owner[1], !!owner[2]);
	}
	const share = /^\/v1\/shared\/([0-9a-f]{32})$/.exec(path);
	if (share && req.method === "GET") {
		const id = share[1];
		const key = await digest("share/" + id + "/" + credential(req));
		const row =
			await env.DB.prepare(`SELECT payload,link_until FROM reports WHERE id=? AND link_digest=?
      AND expires>unixepoch() AND link_until>unixepoch()`)
				.bind(id, key)
				.first<{ payload: string; link_until: number }>();
		if (!row) {
			throw new HttpError(404);
		}
		return json({
			summary: sharedSummary(JSON.parse(row.payload)),
			expiresAt: expiresAt(row.link_until),
		});
	}
	throw new HttpError(404);
}

export default {
	async fetch(request: Request): Promise<Response> {
		try {
			return await route(request);
		} catch (error) {
			const status = error instanceof HttpError ? error.status : 500;
			return json({ error: status === 500 ? "Service unavailable" : "Request rejected" }, status);
		}
	},
} satisfies ExportedHandler;
