// SPDX-License-Identifier: AGPL-3.0-only
import { z } from "zod";
import { digest, isHistogram, periods, usageThreshold, windowStart } from "./publication.ts";
import { usageSchema } from "./schema.ts";

const windows = [7, 30] as const;
export const statusSchema = z.strictObject({ installationID: usageSchema.shape.requestID });
export const versionSchema = statusSchema.extend({
	appVersion: usageSchema.shape.appVersion.unwrap(),
});

function memberKey(dimension: string, token: string) {
	return digest("activity/" + dimension + "/" + token);
}

export async function hasActivity(db: D1Database, installationID: string) {
	const today = new Date();
	const member = await memberKey("installs", installationID);
	return !!(await db
		.prepare("SELECT 1 FROM usage_activity WHERE member=? AND last_day BETWEEN ? AND ?")
		.bind(member, windowStart(today, 30), windowStart(today, 1))
		.first());
}

// Reconcile only the running version of a known installation. Reuse its last
// activity date so a version correction never creates or extends participation.
export async function syncVersion(
	db: D1Database,
	{ installationID, appVersion }: z.infer<typeof versionSchema>,
) {
	const now = new Date();
	const [install, version] = await Promise.all([
		memberKey("installs", installationID),
		memberKey("appVersion", installationID),
	]);
	const result = await db
		.prepare(`INSERT INTO usage_activity(member,dimension,bucket,last_day)
		SELECT ?1,'appVersion',?2,last_day FROM usage_activity
		WHERE member=?3 AND dimension='installs' AND last_day BETWEEN ?4 AND ?5
		ON CONFLICT(member) DO UPDATE SET bucket=excluded.bucket,last_day=excluded.last_day
		RETURNING bucket`)
		.bind(version, appVersion, install, windowStart(now, 30), windowStart(now, 1))
		.first<string>("bucket");
	return result === appVersion;
}

// Check the version actually stored in the same transaction, including retries.
// Return only a match bit, never the existing value or a membership digest.
export async function versionReceipt(db: D1Database, installationID: string, appVersion: string) {
	return db
		.prepare(
			"SELECT 1 AS matched FROM usage_activity WHERE member=? AND dimension='appVersion' AND bucket=?",
		)
		.bind(await memberKey("appVersion", installationID), appVersion);
}

// These statements run inside the receipt transaction, before its temporary marker is removed.
export async function rollingWrites(
	db: D1Database,
	day: string,
	marker: string,
	rows: Array<[string, string, number]>,
	token: string,
) {
	const { fields = [], bins = [] } = Object.groupBy(rows, ([dimension]) =>
		isHistogram(dimension) ? "bins" : "fields",
	);
	const members = await Promise.all(
		fields.map(async ([dimension, bucket]) => [
			await memberKey(dimension, token),
			dimension,
			bucket,
		]),
	);

	return [
		db
			.prepare(`INSERT INTO usage_activity(member,dimension,bucket,last_day)
		SELECT json_extract(value,'$[0]'),json_extract(value,'$[1]'),json_extract(value,'$[2]'),?1
		FROM json_each(?3) WHERE EXISTS(SELECT 1 FROM usage_v2_receipts WHERE valid_through=?1 AND digest=?2)
		ON CONFLICT(member) DO UPDATE SET bucket=excluded.bucket,last_day=excluded.last_day
		WHERE excluded.last_day>=usage_activity.last_day`)
			.bind(day, marker, JSON.stringify(members)),
		db
			.prepare(`INSERT INTO usage_daily_bins(day,dimension,bucket,samples)
		SELECT ?1,json_extract(value,'$[0]'),json_extract(value,'$[1]'),json_extract(value,'$[2]')
		FROM json_each(?3) WHERE EXISTS(SELECT 1 FROM usage_v2_receipts WHERE valid_through=?1 AND digest=?2)
		ON CONFLICT(day,dimension,bucket) DO UPDATE SET samples=samples+excluded.samples`)
			.bind(day, marker, JSON.stringify(bins)),
	];
}

// Read both windows in a single snapshot. Only UTC dates within each window participate.
export async function rollingStatistics(db: D1Database) {
	const now = new Date();
	const through = windowStart(now, 1);
	const ranges = windows.map((days) => ({ days, from: windowStart(now, days), through }));
	const { results } = await db
		.prepare(`WITH ranges(period) AS (VALUES(?1),(?2))
		SELECT period, dimension, bucket, count(*) AS samples
		FROM ranges JOIN usage_activity ON last_day BETWEEN period AND ?3
		GROUP BY period,dimension,bucket
		UNION ALL
		SELECT period, dimension, bucket, sum(samples) AS samples
		FROM ranges JOIN usage_daily_bins ON day BETWEEN period AND ?3
		GROUP BY period,dimension,bucket
		ORDER BY period,dimension,bucket`)
		.bind(ranges[0].from, ranges[1].from, through)
		.all<{ period: string; dimension: string; bucket: string; samples: number }>();
	const available = periods(results, usageThreshold);
	return {
		generatedAt: now.toISOString(),
		threshold: usageThreshold,
		windows: ranges.map((range) => {
			const period = available.find((p) => p.period === range.from);
			return { ...range, installations: period?.installations ?? 0, groups: period?.groups ?? [] };
		}),
	};
}
