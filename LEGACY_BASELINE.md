# Characterization-only legacy baseline

This baseline exists only to make the contained Ruby 2.7 scanner reproducible
while its unsafe paths are replaced. It is EOL, unsupported, and must not be
published as a production runtime.

## Locked runtime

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

Run `./script/worker clean-build` twice and compare
`./script/worker dependencies` output. Both the lockfile and dependency-graph
fingerprints must match. The command also runs `bundle check` inside the
worker, so package verification does not depend on host Ruby.

The legacy runtime and base remain the named compatibility and support
blockers. A read-only GitHub Advisory Database sweep on
`2026-07-31T01:53:27-0500` matched 73 published advisories against installed
versions: 1 critical, 30 high, 20 medium, and 22 low. The critical match is
`GHSA-353f-x4gh-cqq8` for Nokogiri `1.15.7`; Bundler, concurrent-ruby, msgpack,
net-imap, Nokogiri, Oj, Puma, Rack, and Sinatra also matched advisories.

This is containment evidence, not risk acceptance or a clean audit. A2 adds no
audit or license-inventory dependency; A3 owns the repeatable audit/SBOM gate,
and A7 must resolve or explicitly accept remaining findings before the legacy
runtime can leave characterization-only use.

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
