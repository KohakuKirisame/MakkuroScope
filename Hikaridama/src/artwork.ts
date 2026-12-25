// SPDX-License-Identifier: AGPL-3.0-only
// Stroke icons inherit the foreground color of their control.
const paths = {
	download: "M12 3v12m-5-5 5 5 5-5M4 15v4a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4",
	expand: "M14 4h6v6M20 4l-7 7M10 20H4v-6m0 6 7-7",
	close: "m5 5 14 14m0-14L5 19",
	left: "m15 5-7 7 7 7",
	right: "m9 5 7 7-7 7",
	code: "m7 7-5 5 5 5m10-10 5 5-5 5M14 4l-4 16",
	copy: "M9 8h10a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9a2 2 0 0 1-2-2V10a2 2 0 0 1 2-2ZM3 16V4a2 2 0 0 1 2-2h10",
	power: "M14 2 4 14h7l-1 8 10-12h-7z",
	data: "M3 7h17l-5-5m6 15H4l5 5",
	wave: "M1 12h5l4-9 4 18 4-9h5",
	cable: "M9 3h6v5H9zM7 8h10v5a3 3 0 0 1-3 3h-4a3 3 0 0 1-3-3zM12 16v6",
	sd: "M5 8l6-6h6a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2zM12 6v4m3-4v4M8 13h8v6H8z",
	random:
		"M3 6h2c5 0 8 12 13 12h3m-4-4 4 4-4 4M3 18h2c2 0 3-1 5-4m4-5c1.5-2 2.5-3 4-3h3m-4-4 4 4-4 4",
	timer: "M9 2h6m-3 0v3m6 2 2-2M12 9v5l3 2M21 14a9 9 0 1 1-18 0 9 9 0 1 1 18 0Z",
	menu: "M3 7h18M3 17h18",
	issue:
		"M21 11a9 9 0 0 1-9 9 10 10 0 0 1-4-1l-5 2 1.5-5A9 9 0 1 1 21 11ZM8 11h.1m3.9 0h.1m3.9 0h.1",
	lock: "M7 10V7a5 5 0 1 1 10 0v3M5 10h14a1 1 0 0 1 1 1v9a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-9a1 1 0 0 1 1-1ZM12 14v3",
};

export function icon(name: keyof typeof paths) {
	return `<svg class="icon" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name]}"/></svg>`;
}

// Signal paths share one curve. The moving strokes follow the bends of the cable.
export const cable = `<svg class="wire" viewBox="0 0 900 250" aria-hidden="true" fill="none">
<defs>
 <path id="lead" d="M259 108C409 188 515 210 654 129C736 81 804 46 916 52L2200 125"/>
 <linearGradient id="braid" x1="0" x2="0.35" y2="1">
 <stop stop-color="#92d7ca"/><stop offset=".25" stop-color="#537d7b"/><stop offset=".65" stop-color="#25444a"/><stop offset="1" stop-color="#66898e"/>
 </linearGradient>
 <pattern id="weave" width="7" height="7" patternUnits="userSpaceOnUse" patternTransform="rotate(12)">
 <path d="M0 0l7 7M-3.5 3.5 0 7M7 0l3.5 3.5M7 0 0 7" stroke="#041117" stroke-width="2.3" opacity=".66"/>
 </pattern>
 <linearGradient id="alloy" x2="0" y2="1">
 <stop stop-color="#e7fffb"/><stop offset=".09" stop-color="#7c9899"/><stop offset=".33" stop-color="#ebf6f7"/><stop offset=".66" stop-color="#b5bebd"/><stop offset=".8" stop-color="#687c81"/><stop offset=".94" stop-color="#34464e"/><stop offset="1" stop-color="#b3c9cc"/>
 </linearGradient>
 <linearGradient id="shell" x2="0" y2="1">
 <stop stop-color="#9acdc5"/><stop offset=".05" stop-color="#688c8d"/><stop offset=".18" stop-color="#3e565c"/><stop offset=".61" stop-color="#1b3037"/><stop offset=".9" stop-color="#0b181e"/><stop offset="1" stop-color="#34494f"/>
 </linearGradient>
 <linearGradient id="sleeve" x2="0" y2="1">
 <stop stop-color="#5a7575"/><stop offset=".3" stop-color="#2a3a40"/><stop offset=".82" stop-color="#0a141b"/><stop offset="1" stop-color="#22383c"/>
 </linearGradient>
</defs>
<g stroke-linecap="round">
 <use href="#lead" stroke="#041015" stroke-width="31"/>
 <use href="#lead" stroke="url(#braid)" stroke-width="27"/>
 <use href="#lead" stroke="url(#weave)" stroke-width="27"/>
 <use href="#lead" transform="translate(0,-10)" stroke="#bceee1" stroke-width="2" opacity=".36"/>
 <use href="#lead" transform="translate(0,8)" stroke="#06141d" stroke-width="9" opacity=".55"/>
 <use class="current" href="#lead" stroke="#9dffe2" stroke-width="3" stroke-dasharray="14 820"/>
 <use class="current echo" href="#lead" stroke="#73f5ce" stroke-width="10" stroke-dasharray="14 820"/>
</g>
<g transform="translate(259 108) rotate(27)">
 <path d="M-58-22C-33-22-29-17-1-17Q5-16 5 0T-1 17C-29 17-33 22-58 22Z" fill="url(#sleeve)"/>
 <rect x="-237" y="-25" width="71" height="50" rx="8" fill="url(#alloy)" stroke="#9db0b4"/>
 <rect x="-241" y="-24" width="13" height="48" rx="7" fill="#24393c" stroke="#d6e5e3" stroke-width="2"/>
 <rect x="-236" y="-19" width="3" height="38" rx="1.5" fill="#728783"/>
 <path d="M-224-20h35M-222 19h35" stroke="#263e4d" opacity=".55"/>
 <rect x="-181" y="-38" width="133" height="76" rx="14" fill="url(#shell)" stroke="#547576"/>
 <path d="M-176-27q-3 28 0 54" stroke="#b5ded8" opacity=".65"/>
 <path d="M-61-37q7 35 0 74" stroke="#081820" stroke-width="4"/>
 <path d="M-61-36q6 35 0 72" stroke="#8ffad7" stroke-width="2"/>
 <path d="M-103-10h-14l-12 11h12l-9 13 25-17h-13Z" fill="#bffbe6"/>
</g>
</svg>`;

export const traces = `<svg class="traces" viewBox="0 0 960 740" aria-hidden="true" fill="none">
 <defs>
 <path id="trace" d="M14 595h110l112-112h438l139-139h164"/>
 <path id="return" d="M0 210h156l94-94h317l80-80h320"/>
 </defs>
 <g stroke="currentColor">
 ${[0, 12, 24, 36].map((y) => `<use href="#trace" y="${y}"/><use href="#return" y="${y}"/>`).join("")}
 </g>
 <g stroke="#7defd0" stroke-width="2.5" stroke-linecap="round" stroke-dasharray="8 1020">
 <use class="pulse" href="#trace" y="12"/><use class="pulse alt" href="#return" y="24"/>
 </g>
</svg>`;
