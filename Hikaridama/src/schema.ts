// SPDX-License-Identifier: AGPL-3.0-only
import { z } from "zod";

export class HttpError extends Error {
	constructor(public readonly status: number) {
		super("Request rejected");
	}
}

const index = z.int().min(1).max(16);
const deviceIndex = z.int().min(1).max(128);
const count = z.int().min(1).max(10_000_000);
const code16 = z.int().min(0).max(65_535);
const version = z.string().regex(/^\d{1,3}\.\d{1,3}(\.\d{1,3})?$/);
const model = z
	.string()
	.regex(/^(Mac|MacBookPro|MacBookAir|Macmini|MacPro|iMac|iMacPro|MacBook)\d{1,2},\d{1,2}$/);
const metricUnit = {
	linkTransmit: "Gb/s",
	linkReceive: "Gb/s",
	usbNegotiated: "Gb/s",
	pdContract: "W",
	batteryPower: "W",
	systemInputPower: "W",
	portInputPower: "W",
	portOutputPower: "W",
	cpuTemperature: "C",
	gpuTemperature: "C",
	batteryTemperature: "C",
	cpuUse: "%",
	gpuUse: "%",
	memoryUse: "%",
} as const;
const value = z.number().min(-1_000_000).max(1_000_000);
const metric = z
	.strictObject({
		code: z.enum([
			"linkTransmit",
			"linkReceive",
			"usbNegotiated",
			"pdContract",
			"batteryPower",
			"systemInputPower",
			"portInputPower",
			"portOutputPower",
			"cpuTemperature",
			"gpuTemperature",
			"batteryTemperature",
			"cpuUse",
			"gpuUse",
			"memoryUse",
		]),
		portIndex: index.optional(),
		deviceIndex: deviceIndex.optional(),
		unit: z.enum(["Gb/s", "W", "C", "%"]),
		samples: count,
		min: value,
		max: value,
		mean: value,
	})
	.refine((m) => m.min <= m.mean && m.mean <= m.max && metricUnit[m.code] === m.unit);
const eventCode = z.enum([
	"port.connected",
	"port.disconnected",
	"device.connected",
	"device.disconnected",
	"protocol.changed",
	"protocol.downgraded",
	"protocol.rate",
	"interface.counter-reset",
	"interface.disconnect",
	"interface.error",
	"power.overcurrent",
	"power.fluctuation",
	"power.voltage",
	"power.source",
	"power.contract",
	"temperature.high",
	"temperature.rise",
	"thermal.changed",
	"system.sleep",
	"system.wake",
	"observation.gap",
]);
const port = z.strictObject({
	index,
	connected: z.boolean().optional(),
	protocols: z
		.array(z.enum(["USB2", "USB3", "USB4", "Thunderbolt", "DisplayPort", "HDMI", "PCIe"]))
		.max(7)
		.optional(),
	powerRole: z.enum(["source", "sink", "dual"]).optional(),
	cableType: z.enum(["active", "passive"]).optional(),
	liquidDetected: z.boolean().optional(),
	faults: z
		.array(
			z.strictObject({
				code: z.enum(["errors", "resets", "overcurrent", "unexpectedDisconnects"]),
				count: z.int().nonnegative(),
			}),
		)
		.max(4),
});
export const reportSchema = z
	.strictObject({
		schema: z.literal(1),
		source: z.enum(["diagnosis", "session"]),
		environmentSource: z.enum(["recorded", "sharing"]),
		contribute: z.boolean(),
		model: model.optional(),
		chip: z
			.string()
			.regex(/^Apple M[1-9]\d?( (Pro|Max|Ultra))?$/)
			.optional(),
		osVersion: z.string().regex(/^\d{1,2}\.\d{1,2}(\.\d{1,2})?$/),
		build: z
			.string()
			.regex(/^\d{2}[A-Z]\d{1,5}[a-z]?$/)
			.optional(),
		appVersion: z.string().regex(/^\d{1,3}\.\d{1,3}\.\d{1,3}$/),
		durationSeconds: z.number().min(0).max(31_622_400),
		sampleCount: z.int().min(0).max(10_000_000),
		ports: z.array(port).max(16),
		devices: z
			.array(
				z.strictObject({
					index: deviceIndex,
					portIndex: index.optional(),
					vendorID: code16.optional(),
					productID: code16.optional(),
				}),
			)
			.max(128),
		metrics: z.array(metric).max(128),
		events: z.array(z.strictObject({ code: eventCode, count })).max(32),
		diagnoses: z
			.array(
				z.strictObject({
					category: z.enum(["disconnect", "protocol", "power", "temperature", "interface"]),
					confidence: z.enum(["low", "medium", "high"]),
					count,
				}),
			)
			.max(15),
	})
	.refine((row) => {
		const ports = new Set(row.ports.map((i) => i.index));
		const devices = new Set(row.devices.map((i) => i.index));
		return (
			ports.size === row.ports.length &&
			devices.size === row.devices.length &&
			row.devices.every((d) => !d.portIndex || ports.has(d.portIndex)) &&
			row.metrics.every(
				(m) =>
					(!m.portIndex || ports.has(m.portIndex)) &&
					(!m.deviceIndex || devices.has(m.deviceIndex)),
			)
		);
	});

// This allowlist is the entire share-link contract, including for previously issued links.
// Never serialize the submission itself or any of its nested records.
export function sharedSummary(value: unknown) {
	const { ports, diagnoses } = reportSchema.parse(value);
	return {
		protocols: [...new Set(ports.flatMap((p) => p.protocols ?? []))].sort(),
		cableTypes: [...new Set(ports.flatMap((p) => (p.cableType ? [p.cableType] : [])))].sort(),
		findings: [...new Set(diagnoses.map((d) => d.category))].sort(),
	};
}

export const linkSchema = z.strictObject({ hours: z.int().min(1).max(168) });
const histogram = z.array(z.int().min(0).max(10_000_000)).length(7);
export const usageSchema = z.strictObject({
	schema: z.literal(1),
	month: z.string().regex(/^20\d\d-(0[1-9]|1[0-2])$/),
	requestID: z.string().regex(/^[a-f0-9]{32}$/),
	model: z
		.string()
		.regex(/^[A-Za-z]{2,20}\d{1,3},\d{1,3}$/)
		.optional(),
	osVersion: version.optional(),
	appVersion: version.optional(),
	bins: z.strictObject({
		charging: histogram,
		link: histogram,
		throughput: histogram,
		adapter: histogram,
		contract: histogram,
	}),
});
export type Usage = z.infer<typeof usageSchema>;

export async function receive<T>(
	request: Request,
	schema: z.ZodType<T>,
	limit: number,
): Promise<T> {
	if (!/^application\/json(?:\s*;|$)/i.test(request.headers.get("content-type") ?? "")) {
		throw new HttpError(415);
	}
	if (Number(request.headers.get("content-length")) > limit) {
		throw new HttpError(413);
	}
	if (!request.body) {
		throw new HttpError(400);
	}
	const bytes = new Uint8Array(limit);
	const reader = request.body.getReader();
	let length = 0;
	while (true) {
		const part = await reader.read();
		if (part.done) {
			break;
		}
		const chunk: unknown = part.value;
		if (!ArrayBuffer.isView(chunk)) {
			throw new HttpError(400);
		}
		if (length + chunk.byteLength > limit) {
			await reader.cancel();
			throw new HttpError(413);
		}
		bytes.set(new Uint8Array(chunk.buffer, chunk.byteOffset, chunk.byteLength), length);
		length += chunk.byteLength;
	}
	try {
		const candidate: unknown = JSON.parse(
			new TextDecoder("utf-8", { fatal: true }).decode(bytes.subarray(0, length)),
		);
		return schema.parse(candidate);
	} catch {
		throw new HttpError(400);
	}
}
