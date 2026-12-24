// SPDX-License-Identifier: AGPL-3.0-only
import { HttpError } from "./schema.ts";
import type { Usage } from "./schema.ts";

export const usageThreshold = 1;
export const diagnosticThreshold = 5;
// The shipped 1.0.0 app rejects /v1/statistics unless its threshold is exactly five.
export const legacyUsageThreshold = 5;
export const dimensions = [
	"model",
	"osVersion",
	"appVersion",
	"charging",
	"link",
	"throughput",
	"adapter",
	"contract",
] as const;
const buckets = {
	charging: [5, 15, 30, 60, 100, 140],
	adapter: [5, 15, 30, 60, 100, 140],
	contract: [5, 15, 30, 60, 100, 140],
	link: [0.48, 5, 10, 20, 40, 80],
	throughput: [100, 250, 500, 1000, 2000, 4000],
};
export function isHistogram(dimension: string): dimension is keyof typeof buckets {
	return Object.hasOwn(buckets, dimension);
}
function labels(key: keyof typeof buckets, index: number) {
	const edges = buckets[key];
	const unit = key === "link" ? "Gb/s" : key === "throughput" ? "MB/s" : "W";
	const low = index === 0 ? 0 : edges[index - 1];
	return (index === edges.length ? low + "+" : low + "–<" + edges[index]) + " " + unit;
}
export async function digest(value: string): Promise<string> {
	const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
	return Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, "0")).join("");
}
export function randomToken() {
	return Array.from(crypto.getRandomValues(new Uint8Array(32)), (b) =>
		b.toString(16).padStart(2, "0"),
	).join("");
}
function cutoff(now: Date) {
	return new Date(Date.UTC(now.getUTCFullYear() - 1, now.getUTCMonth(), 1))
		.toISOString()
		.slice(0, 7);
}
export function earliestUsageDay(now: Date) {
	return windowStart(now, 36);
}
export function windowStart(now: Date, days: number) {
	return new Date(now.getTime() - (days - 1) * 86_400_000).toISOString().slice(0, 10);
}
export function usageRows(data: Pick<Usage, "model" | "osVersion" | "appVersion" | "bins">) {
	const rows: Array<[string, string, number]> = [["installs", "all", 1]];
	for (const key of ["model", "osVersion", "appVersion"] as const) {
		const item = data[key];
		if (item !== undefined) {
			rows.push([key, item, 1]);
		}
	}
	for (const key of ["charging", "link", "throughput", "adapter", "contract"] as const) {
		for (const [i, n] of data.bins[key].entries()) {
			if (n > 0) {
				rows.push([key, String(i), n]);
			}
		}
	}
	return rows;
}
export async function recordUsage(db: D1Database, data: Usage) {
	const now = new Date();
	if (data.month < cutoff(now) || data.month > now.toISOString().slice(0, 7)) {
		throw new HttpError(422);
	}
	const rows = usageRows(data);
	const id = await digest("usage/" + data.month + "/" + data.requestID);
	const nonce = randomToken();
	// D1 batch is atomic. Only the successful receipt insertion owns this transaction.
	// Never save a row containing an installation's attributes and histogram together.
	await db.batch([
		db
			.prepare(
				"INSERT OR IGNORE INTO usage_receipts(month,request_digest,transaction_id) VALUES(?,?,?)",
			)
			.bind(data.month, id, nonce),
		db
			.prepare(`INSERT INTO usage_totals(month,dimension,bucket,samples,contributors)
      SELECT ?1,json_extract(value,'$[0]'),json_extract(value,'$[1]'),json_extract(value,'$[2]'),1
      FROM json_each(?2) WHERE EXISTS(SELECT 1 FROM usage_receipts WHERE month=?1 AND request_digest=?3 AND transaction_id=?4)
      ON CONFLICT(month,dimension,bucket) DO UPDATE SET samples=samples+excluded.samples, contributors=contributors+1`)
			.bind(data.month, JSON.stringify(rows), id, nonce),
	]);
}
type Total = ({ period: string } | { month: string }) & {
	dimension: string;
	bucket: string;
	samples: number;
	contributors?: number;
};
export function periods(rows: Array<Total>, threshold: number) {
	const grouped = Map.groupBy(rows, (row) => ("period" in row ? row.period : row.month));
	return Array.from(grouped.keys())
		.sort()
		.reverse()
		.flatMap((period) => {
			const current = grouped.get(period) ?? [];
			const installations = current.find((r) => r.dimension === "installs")?.samples ?? 0;
			if (installations < threshold) {
				return [];
			}
			const groups = dimensions.map((id) => {
				const all = current.filter((r) => r.dimension === id);
				const visible = all.filter((r) =>
					threshold === 1 ? r.samples > 0 : (r.contributors ?? 0) >= threshold,
				);
				const sampleBased = isHistogram(id);
				const valid = visible.length ? all.reduce((n, r) => n + r.samples, 0) : 0;
				const items = visible
					.sort((a, b) =>
						sampleBased ? Number(a.bucket) - Number(b.bucket) : b.samples - a.samples,
					)
					.map((row) => ({
						label: sampleBased ? labels(id, Number(row.bucket)) : row.bucket,
						count: row.samples,
						percent: Math.round((row.samples * 10_000) / valid) / 100,
					}));
				return {
					id,
					basis: sampleBased ? "samples" : "installations",
					valid,
					suppressed: all.length > visible.length,
					items,
				};
			});
			return [{ period, installations, groups }];
		});
}
export function buildSummary(rows: Array<Total>, time: Date, threshold = usageThreshold) {
	const visible = periods(rows, threshold);
	const months = visible
		.filter((r) => r.period.length === 7)
		.map(({ period, ...rest }) => ({ month: period, ...rest }));
	const weeks = visible
		.filter((r) => r.period.length === 10)
		.map(({ period, ...rest }) => ({ week: period, ...rest }));
	return { generatedAt: time.toISOString(), threshold, months, weeks };
}

export async function publish(db: D1Database) {
	const now = new Date();
	const t = Math.floor(now.getTime() / 1000);
	await db.batch([
		db.prepare("DELETE FROM reports WHERE expires<=?").bind(t),
		db.prepare("UPDATE reports SET link_digest=NULL,link_until=NULL WHERE link_until<=?").bind(t),
		db.prepare("DELETE FROM usage_receipts WHERE month<?").bind(cutoff(now)),
		db.prepare("DELETE FROM usage_v2_receipts WHERE valid_through<?").bind(earliestUsageDay(now)),
		db.prepare("DELETE FROM usage_activity WHERE last_day<?").bind(windowStart(now, 30)),
		db.prepare("DELETE FROM usage_daily_bins WHERE day<?").bind(windowStart(now, 30)),
	]);
	// Legacy summaries only contribute to months. Never infer weekly data from them.
	const totals = await db
		.prepare(`SELECT period, dimension, bucket, SUM(samples) AS samples, SUM(contributors) AS contributors
      FROM (
        SELECT month AS period, dimension, bucket, samples, contributors FROM usage_totals
        UNION ALL
        SELECT period, dimension, bucket, samples, contributors FROM usage_period_totals
      ) GROUP BY period, dimension, bucket ORDER BY period DESC, dimension, bucket`)
		.all<Total>();
	const summary = buildSummary(totals.results, now);
	const legacy = buildSummary(totals.results, now, legacyUsageThreshold);
	await db
		.prepare("INSERT OR REPLACE INTO published(name,payload) VALUES('usage_v2',?),('usage',?)")
		.bind(JSON.stringify(summary), JSON.stringify(legacy))
		.run();
	return summary;
}

export async function community(db: D1Database) {
	// UNION counts a report once per feature, even with multiple identical ports.
	// Coverage counts only reports represented in published groups.
	const query = `WITH approved AS (
		SELECT id, review AS status, json_extract(payload,'$.model') AS model,
			CAST(CAST(json_extract(payload,'$.osVersion') AS INTEGER) AS TEXT) AS osVersion,
			json_extract(payload,'$.ports') AS ports
		FROM reports WHERE consent=1 AND expires>unixepoch()
			AND review IN('compatible','limited','incompatible')
	), features AS (
		SELECT a.id,model,osVersion,status,'port' AS category,t.value AS label
		FROM approved a,json_each(a.ports) p,json_each(p.value,'$.protocols') t
		UNION SELECT a.id,model,osVersion,status,'cable',json_extract(p.value,'$.cableType')
		FROM approved a,json_each(a.ports) p WHERE json_extract(p.value,'$.cableType') IS NOT NULL
	), counted AS (
		SELECT *,count(*) OVER (PARTITION BY model,osVersion,status,category,label) AS reports
		FROM features
	), visible AS (SELECT * FROM counted WHERE reports>=?)
	SELECT DISTINCT model,osVersion,status,category,label,reports,
		(SELECT count(DISTINCT id) FROM visible) AS reportCount,
		(SELECT count(DISTINCT model) FROM visible) AS modelCount
	FROM visible ORDER BY reports DESC,category,label,model,osVersion,status LIMIT 1000`;
	const { results } = await db.prepare(query).bind(diagnosticThreshold).all<{
		model: string | null;
		osVersion: string;
		status: string;
		category: string;
		label: string;
		reports: number;
		reportCount: number;
		modelCount: number;
	}>();
	const coverage = { reports: results[0]?.reportCount ?? 0, models: results[0]?.modelCount ?? 0 };
	const items = results.map(({ model, osVersion, status, category, label, reports }) => ({
		model,
		osVersion,
		status,
		category,
		label,
		reports,
	}));
	return { coverage, items, verification: "reviewed" };
}
