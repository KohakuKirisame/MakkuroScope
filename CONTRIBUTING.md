# Contributing to MakkuroScope

## Participation policy

In official project workflows, the maintainers prohibit Anthropic, anyone acting on its behalf, and anyone using Anthropic products or services from obtaining, modifying, developing derivatives of, or redistributing MakkuroScope. This includes Claude, Claude Code, and integrations backed by Anthropic models.

Do not submit project files, patches, or diagnostic data to those services. Maintainers will decline contributions prepared in violation of this policy. The policy governs participation in the official project. It does not amend the [AGPLv3 license](LICENSE) or restrict recipients’ rights under it.

## Report a hardware issue

Include your Mac model, macOS version, connection path, expected result, and what MakkuroScope showed. When reporting a port issue, describe any hub, dock, or adapter in the path.

Review excerpts before sharing. Omit serial numbers, hardware UUIDs, account names, personal paths, network identifiers, and raw registry dumps. A small synthetic example is often enough.

## Submit a change

1. Build with `make app` on macOS 14 or later using Xcode with Swift 6.
2. Keep hardware reads and conversions in the relevant Swift module. Assemble snapshots in `ScopeCore`. Use the same values and units in the app and CLI. Document the source of each new reading and how missing data appears.
3. Keep changes focused. For logic changes, add a small regression case when useful. Run `swift test` for the core tests.
4. Explain the behavior change and the hardware or sample data you used. Exclude local references, development notes, captures, and build products.

Submit original work you have the right to contribute under AGPL-3.0-only. All features are available without a paid tier.


## Community service

The Worker lives in `Hikaridama/`. With Node.js 24 and the Cloudflare CLI, use `npm ci`, `npm run check`, `npm test -- --run` and `npm run build` in that directory. Use the local Worker runtime and simulated D1 for test reports. Keep production credentials and private links out of commits, test data and logs.

The product pages at `/` and `/zh` use the same SVG resources as the Mac app. The screenshots in `public/screens/` show native SwiftUI views with synthetic readings. Use synthetic data for replacement screenshots and social previews. The Figtree font ships under the license in `public/OFL.txt`.

The project developer reviews opted-in reports from a local interactive terminal authenticated to D1 with `cf`. Run `npm run review -- queue` and `npm run review -- show ID` from `Hikaridama/`. Restrict production D1 access to the developer and the protected deployment workflow. The website, share links and publication endpoint never return complete submissions.

Use `npm run review -- decide ID compatible` only after verifying the reported configuration. The other outcomes are `limited`, `incompatible` and `rejected`. Each decision covers the entire contribution. Reject ambiguous reports. Do not copy private reports into issues or CI artifacts.
