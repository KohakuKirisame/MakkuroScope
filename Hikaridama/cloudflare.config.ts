import { bindings, defineConfig } from "cf/config";
import * as entrypoint from "./src/index.ts" with { type: "cf-worker" };

export default defineConfig({
	worker: {
		name: "makkuroscope-hikaridama",
		compatibilityDate: "2026-12-23",
		entrypoint,
		workersDev: true,
		previewUrls: false,
		observability: {
			redactQueryString: true,
			logs: { enabled: true, headSamplingRate: 1, invocationLogs: true, persist: true },
			traces: { enabled: false, headSamplingRate: 1, persist: true },
			issues: { enabled: false },
		},
		placement: { region: "aws:eu-central-1" },
		env: {
			DB: bindings.d1({
				id: "1c4ab87f-f7a5-4914-98f0-74fef54b3250",
				name: "makkuroscope-hikaridama",
			}),
			WRITE_LIMIT: bindings.rateLimit({ namespace: "5327551", simple: { limit: 30, period: 60 } }),
			READ_LIMIT: bindings.rateLimit({ namespace: "5327552", simple: { limit: 150, period: 60 } }),
			PUBLISH_SECRET: bindings.secret(),
		},
	},
});
