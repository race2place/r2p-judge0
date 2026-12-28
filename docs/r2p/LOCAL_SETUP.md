# Local development

The development VM runs on Linux x86-64 with Docker, Compose v2, Bash,
OpenSSL, Python 3 and mkfs.ext4 with tar support. The tested host had
Ubuntu 26.04, Docker 29.1.3, Compose 2.40.3, e2fsprogs 1.47.2, four CPUs
and 7 GiB RAM. Allow at least 35 GiB for the extracted images and snapshots.
Hardware virtualization is optional. The guest uses QEMU software emulation.

The native host uses cgroup v2. The bundled Isolate 1.8.1 needs cgroup v1
memory and CPU accounting. The guest boots Ubuntu 22.04's 5.15 kernel with
its own controllers. The Docker container runs without privileged mode or
a Docker socket mount. Test workloads run on disposable disk snapshots.

## Build and verify

From the repository root, run these commands on a dedicated development
machine. The initial build downloads the versioned Judge0, PostgreSQL and
Redis images, builds the development bundle and creates local guest disks.
The images used in testing were Judge0 1.13.1, PostgreSQL 16.2 and Redis 7.2.4.

```bash
bash scripts/dev/r2p-prepare-vm
bash scripts/dev/r2p-spec
bash scripts/dev/r2p-vm scripts/dev/r2p-isolate-smoke
bash scripts/dev/r2p-vm scripts/dev/r2p-baseline
bash scripts/dev/r2p-vm scripts/dev/r2p-baseline api
bash scripts/dev/r2p-vm scripts/dev/r2p-baseline batch
bash scripts/dev/r2p-vm scripts/dev/r2p-baseline retry
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp zip
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp security
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp suite
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp failures
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp interruption
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp live
```

The suite uses temporary Compose projects and test-only credentials. Each
VM runs the current checkout. The baseline creates a fresh test database,
loads the schema, applies migrations and seeds the language table. The
offline scripts save their output under `tmp/r2p-vm`. All execution fixtures
use synthetic inputs. Rebuild the dependency disk after Gemfile changes.

## Local HTTP service

```bash
bash scripts/dev/r2p-local start
bash scripts/dev/r2p-local logs
python3 scripts/dev/r2p-http-check
python3 scripts/dev/r2p-benchmark --language 54 --cases 5 --samples 3 --workers 1
bash scripts/dev/r2p-local stop
```

The project is named r2p-judge0-dev and binds 127.0.0.1:2359. The guest
runs both databases on its loopback interface. The token is generated in
`tmp/r2p-vm/dev-token` with mode 0600. Startup can take several minutes
under emulation. Check for the Puma worker boot line before probing HTTP.
Stopping or recreating the guest discards the test database and pending
jobs. The local disk images and token remain in the ignored workspace.
See [API](API.md) for the request, polling and grading contract.

## Upgrade and rollback

For a separate staging deployment, review upstream Judge0 advisories and
pin reviewed image digests. Back up the target PostgreSQL database and
verify restore before running the additive migration. Use a dedicated
guest for each evaluation worker with a separate Isolate hierarchy, a
private /run/r2p directory and a bounded tmpfs at /var/local/lib/isolate.
Set the worker flag only on that host. The evaluation worker command is
`bash scripts/r2p-worker`. Keep the standard worker on an independent host.
Use the [configuration example](r2p.env.example) and provision credentials
through a secret store.

Before disabling or upgrading, stop new requests at the caller and poll
until all accepted evaluations finish. Preserve evidence and reconcile
expired attempts. Route new requests back to the previous engine via the
client feature flag. Keep the additive tables for polling and retention.
A schema rollback would delete evaluation history and requires a separate
approved maintenance operation. The current development VM uses disposable
storage and is unsuitable for a production rollout.
