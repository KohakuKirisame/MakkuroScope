// SPDX-License-Identifier: AGPL-3.0-only
import { downloadUrl, releaseNotes, repo, version } from "./release.ts";

// Use the public origin even when the Worker is requested through another host.
const origin = "https://makkuroscope.app";
export function discovery(zh: boolean, title: string, description: string, nonce: string) {
	const url = origin + (zh ? "/zh" : "/");
	const image = origin + (zh ? "/preview-zh.png" : "/preview.png");
	const app = {
		"@context": "https://schema.org",
		"@type": "SoftwareApplication",
		name: "MakkuroScope",
		url,
		description,
		image,
		screenshot: [
			"overview",
			"contract",
			"links",
			"power",
			"cables",
			"sdxc",
			"random",
			"latency",
		].map((name) => origin + "/screens/" + name + ".png"),
		applicationCategory: "UtilitiesApplication",
		operatingSystem: "macOS 14+",
		processorRequirements: "Apple silicon",
		softwareVersion: version,
		releaseNotes,
		downloadUrl,
		license: repo + "/blob/main/LICENSE",
		isAccessibleForFree: true,
		offers: { "@type": "Offer", price: 0, priceCurrency: "USD" },
	};
	return `<meta name="description" content="${description}">
	<meta name="robots" content="index, follow, max-image-preview:large">
	<link rel="canonical" href="${url}">
	<link rel="alternate" hreflang="en" href="${origin}/">
	<link rel="alternate" hreflang="zh-Hans" href="${origin}/zh">
	<link rel="alternate" hreflang="x-default" href="${origin}/">
	<meta property="og:type" content="website">
	<meta property="og:site_name" content="MakkuroScope">
	<meta property="og:url" content="${url}">
	<meta property="og:locale" content="${zh ? "zh_CN" : "en_US"}">
	<meta property="og:locale:alternate" content="${zh ? "en_US" : "zh_CN"}">
	<meta property="og:title" content="MakkuroScope · ${title}">
	<meta property="og:description" content="${description}">
	<meta property="og:image" content="${image}">
	<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
	<meta property="og:image:alt" content="MakkuroScope · ${title}">
	<meta name="twitter:card" content="summary_large_image">
	<meta name="twitter:image" content="${image}">
	<script nonce="${nonce}" type="application/ld+json">${JSON.stringify(app)}</script>
	<link rel="preload" as="image" href="/screens/overview.png">`;
}
