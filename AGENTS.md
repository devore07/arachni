# Arachni Revamp Agent Instructions

## Container-only workflow

Do not install Ruby, gems, browsers, scanners, or project tooling on the host.
Use the pinned disposable worker:

```sh
./script/worker build
./script/worker clean-build
./script/worker help
./script/worker version
./script/worker fixture
./script/worker check
./script/worker dependencies
./script/worker unsafe-check
./script/worker audit
./script/worker sbom
./script/worker evidence-check
./script/worker characterize
./script/worker characterization-mutations
./script/worker smoke
```

The documented fixture command may only scan the bundled local fixture. The
launcher runs as UID/GID `10001:10001` with no host bind mounts, no outbound
network, a read-only root filesystem, all capabilities dropped,
`no-new-privileges`, one 64 MiB temporary filesystem, 1 CPU, 1 GiB
memory/swap, 256 processes, and a 90-second default runtime. Browser-bearing
safety and characterization gates have 300-second bounds; the complete suite
has an eight-hour bound.

The supported worker base is
`ruby:3.4.10-slim-trixie@sha256:614edae6a80eb2a7cf1984f03a6d814f523a48355e8f96deb5ddd25faa86353e`.
The retained characterization-only base is
`ruby:2.7.5-bullseye@sha256:365df8a52b0cb34939e59c69136f7488aa8d7a8f4c2711af0a1bc25b8e8e6471`.
It is EOL and must not be published or used as a supported production runtime.
Do not change either base, add packages, or change dependency versions without a
capability, version, license, and audit review plus explicit user approval.
