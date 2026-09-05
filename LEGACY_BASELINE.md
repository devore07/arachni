# Characterization-only legacy baseline

This baseline exists only to make the contained Ruby 2.7 scanner reproducible
while its unsafe paths are replaced. It is EOL, unsupported, and must not be
published as a production runtime.

## Current supported worker

Normal development and fixture-only scanning use the pinned A7 worker:

- Base: `ruby:3.4.10-slim-trixie@sha256:614edae6a80eb2a7cf1984f03a6d814f523a48355e8f96deb5ddd25faa86353e`
- Ruby: `3.4.10`
- Bundler: `4.0.17`
- Lockfile SHA-256: `2e6661ce909d431d5212ea13dd5ef32564e826bbce191ce1f13577a55a09a202`
- Installed dependency graph SHA-256: `a6e8fd4125cf852328983c3ab50a1f3786e7c528834c18857e94c01d5e374cbb`
- Chrome Headless Shell/ChromeDriver: `151.0.7922.47`

Run `./script/worker clean-build` twice and compare
`./script/worker dependencies` output. The GitHub Advisory Database returned no
known advisories for Arachni plus the exact 71-component gem SBOM at
`2026-08-02T04:17:08Z`; an exact-version OSV query independently returned zero.
The retained audit and SBOM under `evidence/` are keyed to this graph.

## Historical locked runtime

- Base: `ruby:2.7.5-bullseye@sha256:365df8a52b0cb34939e59c69136f7488aa8d7a8f4c2711af0a1bc25b8e8e6471`
- Ruby: `2.7.5p203` on `aarch64-linux`
- Bundler: `2.1.4`
- Lockfile SHA-256: `bd0352eddb744bcf309e1f2697461523cb59df0978ae4bf80749a9579cf8b653`
- Installed dependency graph SHA-256: `5f9fdf3b545590e724645ec652faa251c4c4b2c66649b5afeab9dcf901650d2d`
- glibc: `2.31-13+deb11u3`
- libcurl: `7.74.0-1.3+deb11u1`
- OpenSSL package/library: `1.1.1n-0+deb11u1` / `OpenSSL 1.1.1n`
- zlib: `1:1.2.11.dfsg-2`
- Nokogiri/libxml2/libxslt: `1.15.7` / `2.11.7` / `1.1.39`

`Gemfile.lock` was copied byte-for-byte from the previously approved A1 image;
no dependency, constraint, or resolved version was added, upgraded, or
substituted. `BUNDLE_FROZEN=true` now makes lock drift a build failure.

These fingerprints are retained A2/A3 evidence. Current `./script/worker`
commands target the supported A7 worker above and are not expected to reproduce
the historical Ruby 2.7 graph.

The legacy runtime and base were the named compatibility and support blockers.
A read-only GitHub Advisory Database sweep refreshed at
`2026-07-31T07:14:05Z` matched 73 records against installed versions: 71 are
active and 2 are withdrawn. Active matches comprise 1 critical, 30 high, 20
medium, and 20 low advisories. The critical match is
`GHSA-353f-x4gh-cqq8` for Nokogiri `1.15.7`; Bundler, concurrent-ruby, msgpack,
net-imap, Nokogiri, Oj, Puma, Rack, and Sinatra also match active advisories.

This was containment evidence, not risk acceptance or a clean audit. The
legacy runtime remains characterization-only; the A7 worker above replaces it
for normal development and scanning.

`./script/worker audit` and `./script/worker sbom` emit deterministic JSON.
`./script/worker evidence-check` verifies those outputs against the retained
files under `evidence/`. The advisory snapshot is intentionally keyed to the
exact frozen graph and must be refreshed when that graph or the source database
changes, and the gate rejects snapshots older than seven days. An affected
audit is evidence, not approval to ship the runtime.

`./script/worker characterize` runs ten fixed-seed, fixture-only or model-level
oracles for crawling, browser-discovery state, element mutation,
signature/differential/timing detection, scope filtering, session recovery,
finding deduplication, and JSON report output. Only RSpec timing/load metadata is
omitted from the reviewed golden record. Run it twice and then run
`./script/worker characterization-mutations` to prove each behavior is
sensitivity-checked.

## Trusted-local legacy escape hatch

Legacy snapshot/profile import and the `exec`, `script`, and `login_script`
plug-ins are denied by default because they deserialize Ruby objects or execute
local code. For reviewed local input only, opt in inside the contained worker:

```sh
ARACHNI_TRUSTED_LOCAL_UNSAFE=1
```

The flag must equal `1`. It does not make the input safe; it temporarily
acknowledges the legacy risk until the replacement formats and execution
boundaries land.
