// SPDX-License-Identifier: AGPL-3.0-only
// Run locally with a maintainer's authenticated cf CLI. Never run this in Actions.
import { execFileSync } from "node:child_process";

const database = "1c4ab87f-f7a5-4914-98f0-74fef54b3250";
const [operation, id, result, ...extra] = process.argv.slice(2);
const writable = ["compatible", "limited", "incompatible", "rejected"];
const eligible = "consent=1 AND expires>unixepoch()";
if (process.env.CI || !process.stdout.isTTY) {
	throw new Error("Review is restricted to a local interactive terminal.");
}
let sql;
let params;
if (operation === "queue" && !id) {
	sql =
		"SELECT id,expires FROM reports WHERE " +
		eligible +
		" AND review IS NULL ORDER BY expires LIMIT 50";
	params = [];
} else if (/^[a-f0-9]{32}$/.test(id ?? "") && operation === "show" && !result) {
	sql = "SELECT payload,review,expires FROM reports WHERE " + eligible + " AND id=?";
	params = [id];
} else if (
	/^[a-f0-9]{32}$/.test(id ?? "") &&
	operation === "decide" &&
	writable.includes(result) &&
	!extra.length
) {
	sql = "UPDATE reports SET review=? WHERE " + eligible + " AND id=? RETURNING id,review";
	params = [result, id];
} else {
	throw new Error(
		"Use npm run review -- queue | show ID | decide ID compatible|limited|incompatible|rejected",
	);
}
execFileSync("cf", ["d1", "query", database, "--body", JSON.stringify({ sql, params })], {
	stdio: "inherit",
});
