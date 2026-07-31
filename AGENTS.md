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
`no-new-privileges`, one 64 MiB temporary filesystem, 1 CPU, 512 MiB
memory/swap, 128 processes, and a 90-second runtime.

The approved characterization-only base is
`ruby:2.7.5-bullseye@sha256:365df8a52b0cb34939e59c69136f7488aa8d7a8f4c2711af0a1bc25b8e8e6471`.
It is EOL and must not be published or used as a supported production runtime.
Do not change this base, add packages, or change dependency versions without a
capability, version, license, and audit review plus explicit user approval.
