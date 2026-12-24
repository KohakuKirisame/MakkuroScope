// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

enum CLIHelp {
    static var text: String {
        var lines: [String] = []
        func note(_ key: String) { lines.append(cliText(key)) }
        func option(_ syntax: String, _ key: String) {
            lines.append("  " + CLITerminal.padded(syntax, to: 29, leading: false) + cliText(key))
        }
        note("Usage: makkuro [options]")
        note("With no options, print a full hardware and monitoring report.")
        option("--language CODE", "Output language: system (default), en, zh-Hans, zh-Hant, fr, de, ja, es.")
        note("Language applies only to readable CLI output; exports and GUI settings are unchanged.")
        lines.append("")
        note("Reports and recorded history:")
        lines += ["  makkuro report [--format text|json|csv]", "  makkuro sessions [--format text|json|csv]",
                  "  makkuro session UUID [--from ISO8601] [--through ISO8601]",
                  "          [--port ID] [--device ID] [--metric ID] [--format text|json|csv]",
                  "  makkuro diagnoses UUID [--from ISO8601] [--through ISO8601] [--format text|json|csv]", ""]
        option("report", "Capture the current hardware report without processes.")
        option("sessions", "List recordings saved by the app.")
        option("session", "Export recorded frames, events and findings.")
        option("diagnoses", "Export the session's diagnostic findings.")
        option("--format FORMAT", "text (default), json, or csv.")
        option("--from, --through", "Inclusive ISO 8601 times with a time zone; fractional seconds are accepted.")
        option("--port, --device, --metric", "Filter by recorded IDs; quote IDs containing spaces.")
        note("History commands only read the local database. Use the app to start, stop and manage recordings.")
        lines.append("")
        note("Hardware interfaces and compatibility:")
        lines += ["  makkuro interfaces", "  makkuro interface-diff BEFORE.json AFTER.json [--format text|json|csv]",
                  "  makkuro compatibility [--format text|json|csv]", ""]
        option("interfaces", "Write one JSON snapshot after 0.75 seconds of sampling; no file is saved.")
        option("interface-diff", "Compare two local interface JSON files, each at most 16 MB.")
        option("compatibility", "Export local compatibility evidence; an empty library produces an empty report.")
        note("These commands stay offline, exclude processes and never start a CPU load.")
        note("Difference and compatibility commands read files without collecting hardware.")
        note("Use the app's Hardware explorer to save evidence, import reports or run a confirmed CPU experiment.")
        note("Output goes to stdout; diagnostics go to stderr.")
        note("Exit codes: 0 success, 64 invalid usage, 65 invalid document, 66 unreadable input, 1 other error.")
        lines.append("")
        note("Monitoring options:")
        option("--json", "Full snapshot JSON; streaming modes use NDJSON.")
        option("--inspect GROUP", "Inspect ports, cables, cards, or displays. Add --json for structured output.")
        option("--topology [text|json|svg]", "Export the USB tree (text by default).")
        option("--dashboard", "Redraw to fit a terminal; pipe output is plain text.")
        option("--live", "Print every sampled frame.")
        option("--watch", "Print only changes at the displayed precision.")
        option("--interval SECONDS", "Streaming interval, 0.1–3600 seconds (default: 2).")
        option("--count N", "Stop after N observations; watch counts unchanged observations too.")
        option("--metrics ID,ID,...", "Select metrics in the given order.")
        option("--list-metrics", "List metric IDs available on this Mac.")
        option("--processes", "Explicitly enable process sampling and output.")
        option("--filter NAME_OR_PID", "Filter process names or PIDs by substring.")
        option("--sort ORDER", "cpu, memory, gpu, power, energy, name, pid (default: cpu).")
        option("--limit N", "Maximum processes shown (default: 20).")
        option("-h, --help", "Show this help.")
        lines.append("")
        note("Continuous modes are mutually exclusive. Process options require --processes.")
        note("The first monitoring frame follows a 0.75-second counter sampling window.")
        note("With --metrics, JSON contains only selected metrics, states and optional processes.")
        note("Watch JSON contains change records with previous/current formatted values.")
        note("Process CPU % uses one logical CPU as 100%; GPU is ms/s and power is CPU W.")
        note("Unavailable values stay missing. Process paths and arguments are never collected.")
        lines.append("")
        note("Examples:")
        lines += ["  makkuro --language zh-Hans --dashboard --processes --sort memory",
                  "  makkuro --live --json --interval 1 --count 10",
                  "  makkuro --watch --metrics cpu,gpu,network.in,network.out",
                  "  makkuro --json --processes --filter Safari --limit 5",
                  "  makkuro sessions --format json", "  makkuro session UUID --port \"USB-C 1\" --format csv",
                  "  makkuro report --format json", "  makkuro interfaces > before.json",
                  "  makkuro interface-diff before.json after.json --format csv", "  makkuro compatibility --format json"]
        return lines.joined(separator: "\n")
    }
}
