# Performance log

Measured with `scripts/bench.sh` on the owner's Mac mini (Apple Silicon, 8 GB),
debug build, local bench pages (no network). Footprint = sum of
`phys_footprint` of the app and every WebKit helper it started (WebContent,
Networking, GPU). Median of 3 runs. `startupMs` = process start →
`applicationDidFinishLaunching` done; `firstLoadMs` = process start → first
tab finished loading. Other jobs were running on the machine (swap ~6 GB), so
compare trends, not single numbers.

Newest first. A change regresses if 1-tab or 5-tab footprint grows > 5% or
startup grows > 20% without a reason written here.

| Date | Change | 1 tab MB | 5 tabs MB | 5 tabs, 4 suspended MB | startupMs | firstLoadMs (1 tab) |
|---|---|---|---|---|---|---|
| 2026-12-27 | baseline: bench harness (#1) | 81.7 | 207.2 | n/a | 221 | 436 |

Per extra live tab: ≈ 31 MB (bench page with 400-row table, 200 cards and a
50k-object JS array).
