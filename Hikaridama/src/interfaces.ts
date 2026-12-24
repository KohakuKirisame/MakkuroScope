// SPDX-License-Identifier: AGPL-3.0-only
import { z } from "zod";
import { digest, randomToken, diagnosticThreshold as threshold } from "./publication.ts";

// Sibyl probe set 1. Never accept user-defined names, values, evidence or a raw capture.
const probes = new Map<string, Array<string>>([
	[
		"Platform",
		[
			"IOAccessoryManager",
			"AppleHDMIPortController",
			"AppleSDXCSlot",
			"AppleSmartBattery",
			"IOAccelerator",
		],
	],
	[
		"IOAccessoryManager",
		[
			"BuiltIn",
			"PortNumber",
			"PortType",
			"ConnectionActive",
			"ConnectionCount",
			"Plug Event Count",
			"Error Count",
			"Reset Count",
			"Unexpected Disconnect Count",
			"Overcurrent Count",
			"PlugOrientation",
			"LDCM_LiquidDetected",
			"Pin Configuration",
		],
	],
	["IOPortTransportStateCC", ["Active", "LaneCount", "MaxLaneCount", "Specification Revision"]],
	["IOPortTransportStateUSB2", ["Active", "LaneCount", "MaxLaneCount"]],
	["IOPortTransportStateUSB3", ["Active", "LaneCount", "MaxLaneCount"]],
	["IOPortTransportStateCIO", ["Active", "LaneCount", "MaxLaneCount", "Tunneled"]],
	["IOPortTransportStateDisplayPort", ["Active", "LaneCount", "MaxLaneCount", "SinkCount"]],
	[
		"AppleHDMIPortController",
		[
			"BuiltIn",
			"PortNumber",
			"ConnectionActive",
			"ConnectionCount",
			"HDMI_HPD",
			"HDMI_HPD-Debounced",
			"ConnectionActiveDurationS",
		],
	],
	[
		"AppleSDXCSlot",
		[
			"BuiltIn",
			"PortNumber",
			"ConnectionCount",
			"Card Present",
			"Host Supports UHS-II",
			"Bus Voltage",
			"AuthorizationPending",
		],
	],
	["IOPortTransportStateSD", ["Active", "Speed Class", "Card Type", "TRM_TransportRestricted"]],
	[
		"AppleSmartBattery",
		[
			"Voltage",
			"Amperage",
			"InstantAmperage",
			"Temperature",
			"CycleCount",
			"CurrentCapacity",
			"MaxCapacity",
			"DesignCapacity",
			"ExternalConnected",
			"IsCharging",
			"FullyCharged",
			"PortControllerInfo",
		],
	],
	["IOBlockStorageDriver", ["Statistics"]],
	["IOAccelerator", ["PerformanceStatistics"]],
	[
		"IOUSBHostDevice",
		[
			"idVendor",
			"idProduct",
			"bDeviceClass",
			"bDeviceSubClass",
			"bDeviceProtocol",
			"bcdUSB",
			"bNumConfigurations",
			"Device Speed",
		],
	],
]);
const types = new Map<string, ReadonlyMap<string, string>>([
	[
		"IOPort",
		new Map([
			["2", "USB-C"],
			["6", "HDMI"],
			["11", "SD card"],
			["17", "MagSafe"],
		]),
	],
	[
		"IOPortFeature",
		new Map([
			["2", "Liquid detection"],
			["3", "Power input"],
		]),
	],
	[
		"IOPortTransportState",
		new Map(["CC", "USB2", "USB3", "CIO", "DisplayPort", "SD"].map((name) => [name, name])),
	],
]);
function permitted(family: string, key: string) {
	const named = probes.get(family);
	if (named) {
		return named.includes(key);
	}
	const type = types.get(family);
	return (
		type !== undefined &&
		(type.has(key) || (/^(0|[1-9][0-9]{0,2})$/.test(key) && Number(key) <= 255))
	);
}
const group = z
	.strictObject({
		family: z.string().min(1).max(64),
		keys: z.array(z.string().min(1).max(64)).min(1).max(64),
	})
	.refine(
		({ family, keys }) =>
			keys.every((key) => permitted(family, key)) && new Set(keys).size === keys.length,
	);
export const interfaceSchema = z
	.strictObject({
		schema: z.literal(1),
		probeSet: z.literal(1),
		requestID: z.string().regex(/^[0-9a-f]{32}$/),
		model: z
			.string()
			.regex(/^(Mac|MacBookPro|MacBookAir|Macmini|MacPro|iMac|iMacPro|MacBook)\d{1,2},\d{1,2}$/),
		osVersion: z.string().regex(/^(?:0|[1-9]\d{0,2})\.(?:0|[1-9]\d{0,2})\.(?:0|[1-9]\d{0,2})$/),
		groups: z.array(group).min(1).max(17),
	})
	.refine(({ groups }) => new Set(groups.map((g) => g.family)).size === groups.length);
type Contribution = z.infer<typeof interfaceSchema>;

export async function recordInterfaces(db: D1Database, data: Contribution) {
	const key = await digest(
		["interfaces", data.probeSet, data.model, data.osVersion, data.requestID].join("/"),
	);
	const tx = randomToken();
	// An empty item represents the eligible denominator. An unavailable family
	// sends no row, so an unobserved peripheral cannot count as a failed probe.
	const pairs = data.groups.flatMap(({ family, keys }) =>
		["", ...keys].map((item) => [family, item]),
	);
	await db.batch([
		db.prepare("INSERT OR IGNORE INTO interface_receipts(digest,nonce) VALUES(?,?)").bind(key, tx),
		db
			.prepare(`INSERT INTO interface_totals(probe_set,model,os_version,family,item,contributors)
 SELECT ?1,?2,?3,json_extract(value,'$[0]'),json_extract(value,'$[1]'),1 FROM json_each(?4)
 WHERE EXISTS(SELECT 1 FROM interface_receipts WHERE digest=?5 AND nonce=?6)
 ON CONFLICT(probe_set,model,os_version,family,item) DO UPDATE SET contributors=contributors+1`)
			.bind(data.probeSet, data.model, data.osVersion, JSON.stringify(pairs), key, tx),
	]);
}

type Row = {
	model: string;
	os_version: string;
	family: string;
	item: string;
	contributors: number;
};
type Signal = {
	model: string;
	osVersion: string;
	previousVersion?: string;
	interface: string;
	kind: "unrecognized" | "new" | "missing";
	observed: number;
	eligible: number;
	previousObserved?: number;
	previousEligible?: number;
};
type Version = { os: string; counts: Map<string, number> };
function rank(version: string) {
	return version.split(".").reduce((n, part) => n * 1000 + Number(part), 0);
}
export function compareInterfaces(rows: Array<Row>): Array<Signal> {
	const cohorts = new Map<string, Map<string, Version>>();
	for (const row of rows) {
		const name = row.model + "/" + row.family;
		const versions = cohorts.get(name) ?? new Map<string, Version>();
		const version = versions.get(row.os_version) ?? {
			os: row.os_version,
			counts: new Map<string, number>(),
		};
		version.counts.set(row.item, row.contributors);
		versions.set(version.os, version);
		cohorts.set(name, versions);
	}
	const result: Array<Signal> = [];
	for (const [name, versions] of cohorts) {
		const [model, family] = name.split("/");
		const ordered = [...versions.values()].sort((a, b) => rank(a.os) - rank(b.os));
		const catalog = types.get(family);
		for (const [index, now] of ordered.entries()) {
			const eligible = now.counts.get("") ?? 0;
			if (eligible < threshold) {
				continue;
			}
			const prior = ordered[index - 1];
			const previousEligible = prior?.counts.get("") ?? 0;
			const keys = new Set([...now.counts.keys(), ...(prior?.counts.keys() ?? [])]);
			for (const key of keys) {
				if (key === "") {
					continue;
				}
				const observed = now.counts.get(key) ?? 0;
				const previousObserved = prior?.counts.get(key) ?? 0;
				const label = catalog?.get(key) ?? (catalog ? "type " + key : key);
				const base = {
					model,
					osVersion: now.os,
					interface: family + " · " + label,
					observed,
					eligible,
				};
				if (catalog && !catalog.has(key) && observed >= threshold) {
					result.push({ ...base, kind: "unrecognized" });
					continue;
				}
				if (!prior || previousEligible < threshold) {
					continue;
				}
				const comparison = {
					...base,
					previousVersion: prior.os,
					previousObserved,
					previousEligible,
				};
				// Require complete absence on one side and at least 80% coverage on the
				// other. A rare port or sporadic USB observation is insufficient evidence.
				if (previousObserved === 0 && observed >= threshold && observed >= eligible * 0.8) {
					result.push({ ...comparison, kind: "new" });
				} else if (
					observed === 0 &&
					previousObserved >= threshold &&
					previousObserved >= previousEligible * 0.8
				) {
					result.push({ ...comparison, kind: "missing" });
				}
			}
		}
	}
	return result
		.sort(
			(a, b) =>
				rank(b.osVersion) - rank(a.osVersion) ||
				a.model.localeCompare(b.model) ||
				a.interface.localeCompare(b.interface),
		)
		.slice(0, 1000);
}
export async function publishInterfaces(db: D1Database) {
	const rows = await db
		.prepare(
			"SELECT model,os_version,family,item,contributors FROM interface_totals WHERE probe_set=1 ORDER BY model,family,os_version,item",
		)
		.all<Row>();
	const data = {
		generatedAt: new Date().toISOString(),
		threshold,
		items: compareInterfaces(rows.results),
	};
	await db
		.prepare("INSERT OR REPLACE INTO published(name,payload) VALUES('interfaces',?)")
		.bind(JSON.stringify(data))
		.run();
	return data;
}
