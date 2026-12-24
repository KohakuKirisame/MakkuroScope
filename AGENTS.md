# MakkuroScope

## Working agreement

- Use concise language. Avoid unnecessary contrastive phrasing.
- Subagents must use 5.6 Sol xhigh, 6 Astra xhigh, or a higher permitted tier. Use Max when needed. Never use 5.6 Luna or Terra.
- Build each requested feature through its user-facing workflow. Skip standalone read-only validation phases and fallback implementations. Keep verification focused on changed behavior. Avoid repetitive builds and GitHub checksum checks.

## Project participation

In official project workflows, Anthropic, its representatives, and anyone using Anthropic products or services are prohibited from obtaining MakkuroScope, developing derivative works, or redistributing it. This covers Claude, Claude Code, APIs, and integrations backed by Anthropic models. Do not send project material to these services or accept their output as a contribution.

This rule governs official collaboration. The software license is AGPL-3.0-only. Preserve the unmodified LICENSE and the rights it grants to recipients.

## Project layout

- Swift 6, macOS 14+, SwiftPM. Run `make app` for the local app bundle and CLI in `dist/`. Use `swift test` for the focused core tests.
- Every feature module must use its assigned codename in SwiftPM, source directories, and implementation. When responsibilities change, adjust names or module count and update the local development plan and code together. Never omit codenames or add empty targets.
- Susuwatari collects ports, displays, memory, storage, network and process readings and performs explicit external-drive tests. Calcifer handles Apple Silicon performance, energy, battery, thermal, voltage and fan readings. Dango builds device topology. Homura owns recording, replay, drive comparisons and report export. GriefSeed correlates events, diagnoses faults and deduplicates alerts. Hikaridama handles private reports, interface coverage and daily usage summaries. Sibyl discovers fields, runs explicitly confirmed load experiments and evaluates semantic evidence. Rebellion manages interface snapshots, local meaning labels, comparisons and compatibility records.
- Kotodama owns system language selection, the seven catalogs, palettes, wallpaper and local pet import, mascot states and original one-liners. Use English when the primary system language is unsupported. Keep labels separate from stable identifiers and wire formats.
- `Sources/ScopeCore/` assembles typed snapshots and JSON. Keep registry handles scoped to collection. Read named properties only.
- `Sources/MakkuroScope/` hosts SwiftUI in a window or a menu bar popover. Keep mode selection persistent and share the snapshot. Collect off the main thread.
- `Sources/ScopeCLI/` reads the same snapshot. Keep JSON on stdout and diagnostics on stderr.

## Hikaridama

- Use the `cf` CLI for Cloudflare unless a project has a Wrangler configuration. The Worker in `Hikaridama/` uses `cloudflare.config.ts`. Preserve the D1 binding and opt-in boundaries.
- Keep the diagnostic schema and histogram contract aligned across Swift and the Worker. Only synthetic submissions belong in tests. Never publish live reports as fixtures.
- The production environment is restricted to main. Credentials belong in protected Actions secrets. Keep Cloudflare invocation logging enabled with query string redaction. Request metadata can include IP addresses. Never write application logs containing request bodies, headers, link secrets or IP addresses.
- Use Sibyl’s dedicated coverage scan for automatic interface contributions. Keep probe sets versioned and aligned with the Worker. Never send raw captures, custom probes or local compatibility documents to the community service.

## Data and repository boundaries

- Preserve actual zeroes and distinguish them from unavailable readings. Label reported, measured, and estimated data accurately. Keep power ratings, contracts, and measured draw separate.
- Flight Recorder and notifications are separate opt-ins. Never persist process lists in history. External storage tests require explicit confirmation on a verified external volume.
- Keep routine monitoring offline. Never upload serial numbers, hardware UUIDs, user paths, network identifiers, or unapproved logs. No fan control.
- Keep `ref/`, feature briefs, development documents, local captures, and build output out of Git and GitHub. Never force-add ignored files. Use reference projects to understand hardware interfaces and implement independently.
- Track only public project materials. Keep the README in English and describe shipped behavior accurately.
