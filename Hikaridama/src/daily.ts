// SPDX-License-Identifier: AGPL-3.0-only
import { z } from "zod";
import { digest, earliestUsageDay, isHistogram, randomToken, usageRows } from "./publication.ts";
import { HttpError, usageSchema } from "./schema.ts";

export const dailyUsageSchema = usageSchema
	.omit({ month: true })
	.extend({
		schema: z.literal(2),
		day: z.iso.date(),
		weekID: usageSchema.shape.requestID,
		monthID: usageSchema.shape.requestID,
	})
	.refine(({ requestID, weekID, monthID }) => new Set([requestID, weekID, monthID]).size === 3);

function isoDay(timestamp: number) {
	return new Date(timestamp).toISOString().slice(0, 10);
}

function periods({ day, weekID, monthID }: z.infer<typeof dailyUsageSchema>) {
	const utc = new Date(day + "T00:00:00Z");
	const monday = utc.getTime() - ((utc.getUTCDay() + 6) % 7) * 86_400_000;
	const monthEnd = Date.UTC(utc.getUTCFullYear(), utc.getUTCMonth() + 1, 0);
	return [
		{ period: isoDay(monday), through: isoDay(monday + 6 * 86_400_000), id: weekID },
		{ period: day.slice(0, 7), through: isoDay(monthEnd), id: monthID },
	];
}

export async function recordDailyUsage(db: D1Database, raw: unknown) {
	const parsed = dailyUsageSchema.safeParse(raw);
	if (!parsed.success) {
		throw new HttpError(400);
	}
	const data = parsed.data;
	const { day } = data;
	const now = new Date();
	if (day < earliestUsageDay(now) || day > isoDay(now.getTime())) {
		throw new HttpError(422);
	}

	// Any one previously used ID makes the entire day a retry. Each domain has
	// an independent digest so receipts cannot join days, periods or attributes.
	const daily = await Promise.all(
		(["requestID", "weekID", "monthID"] as const).map((field) =>
			digest(`usage/v2/day/${day}/${field}/${data[field]}`),
		),
	);
	const rows = usageRows(data);
	const contributions = await Promise.all(
		periods(data).flatMap(({ period, through, id }) =>
			rows.map(async ([dimension, bucket, samples]) => {
				// For installation dimensions the first supplied value received in each
				// period wins. A histogram counts all samples but each contributor once
				// per populated bucket, including when a later day reaches a new bucket.
				const histogram = isHistogram(dimension);
				const scope = histogram ? dimension + "/" + bucket : dimension;
				const tag = await digest(`usage/v2/period/${period}/${scope}/${id}`);
				return { period, through, dimension, bucket, samples, histogram, tag };
			}),
		),
	);
	const receipts = [
		...daily.map((tag) => [day, tag]),
		...contributions.map(({ through, tag }) => [through, tag]),
	];

	// A temporary marker gates both writes in a single D1 transaction. No shared
	// transaction ID, daily payload or per-installation histogram survives commit.
	const marker = randomToken();
	await db.batch([
		db
			.prepare(`INSERT INTO usage_v2_receipts(valid_through,digest)
      SELECT ?1,?2 WHERE NOT EXISTS (
        SELECT 1 FROM usage_v2_receipts WHERE valid_through=?1 AND digest IN (?3,?4,?5)
      )`)
			.bind(day, marker, ...daily),
		db
			.prepare(`WITH incoming AS (
        SELECT json_extract(value,'$.period') AS period, json_extract(value,'$.dimension') AS dimension,
          json_extract(value,'$.bucket') AS bucket, json_extract(value,'$.samples') AS samples,
          json_extract(value,'$.histogram') AS histogram, json_extract(value,'$.through') AS valid_through,
          json_extract(value,'$.tag') AS digest
        FROM json_each(?3)
      )
      INSERT INTO usage_period_totals(period,dimension,bucket,samples,contributors)
      SELECT i.period,i.dimension,i.bucket,i.samples,r.digest IS NULL
      FROM incoming i LEFT JOIN usage_v2_receipts r
        ON r.valid_through=i.valid_through AND r.digest=i.digest
      WHERE (i.histogram OR r.digest IS NULL) AND EXISTS (
        SELECT 1 FROM usage_v2_receipts WHERE valid_through=?1 AND digest=?2
      )
      ON CONFLICT(period,dimension,bucket) DO UPDATE SET
        samples=samples+excluded.samples, contributors=contributors+excluded.contributors`)
			.bind(day, marker, JSON.stringify(contributions)),
		db
			.prepare(`INSERT OR IGNORE INTO usage_v2_receipts(valid_through,digest)
      SELECT json_extract(value,'$[0]'),json_extract(value,'$[1]') FROM json_each(?3)
      WHERE EXISTS (SELECT 1 FROM usage_v2_receipts WHERE valid_through=?1 AND digest=?2)`)
			.bind(day, marker, JSON.stringify(receipts)),
		db
			.prepare("DELETE FROM usage_v2_receipts WHERE valid_through=? AND digest=?")
			.bind(day, marker),
	]);
}
