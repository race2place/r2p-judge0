# Native cgroup v1 staging

Use a dedicated, disposable Linux x86-64 staging VM with cgroup v1,
Docker Engine, Compose v2, Bash, Python 3 and OpenSSL. The deployment
uses a separate database, an evaluation-only API and a configurable set of exclusive
worker slots. A host running legacy Judge0 must never receive
these mounts. Use a separate staging VM even when production already
uses cgroup v1.

The local laptop uses cgroup v2. The staging launcher and benchmark
refuse that host. QEMU is useful for correctness tests. Only a native
staging run can provide capacity evidence.

The default is one worker. For 1, 2, 4 and 6 worker layouts see the
[worker scaling guide](WORKER_SCALING.md). Rebuild both images before
changing counts. Each worker needs a separate prepared slot.

## Build and start

From the repository root on the designated staging host, choose a
versioned image tag. The build uses the pinned Judge0 1.13.1 digest and
the locked Rails production bundle. The API does not need the setuid
Isolate binary. The worker gets only the dedicated cgroup mounts, a
bounded scratch filesystem and four approved devices.

```bash
bash scripts/staging/build phase5-dev
bash scripts/staging/verify phase5-dev
bash scripts/staging/configure phase5-dev
docker compose --env-file deploy/r2p/staging.env.example -f deploy/r2p/compose.yml config --quiet
```

The configure command creates a private file at deploy/r2p/staging.env
with random credentials and a staging identity. It refuses to overwrite
an existing file. The example file contains placeholders only. Do not
commit the generated environment file. Select the desired settings before
starting. Keep the same settings for the API and worker.

On the designated staging VM only, verify the machine identity, empty
Docker host and v1 controllers. The staging administrator marks that
machine with a root-owned copy of its unique machine ID. This is a
deliberate host assignment, separate from the production deployment.

```bash
sudo install -m 0644 /etc/machine-id /etc/r2p-staging-host
sudo bash scripts/staging/prepare
bash scripts/staging/manage start
bash scripts/staging/manage status
bash scripts/staging/manage logs
```

Run `prepare` and `cleanup` as root. Run `manage` as the user who created
the mode-0600 environment file and has local Docker access. If Docker
requires root, use `sudo bash scripts/staging/manage ...` for each action.
Keep the environment file private. The benchmark reads it as its owner.

The preparation script creates dedicated subtrees in the memory,
cpuacct and cpuset controllers. The worker uses a private cgroup root
inside the container. The host scratch mount is limited to 64 MiB and
4096 inodes. It survives a container restart. The named worker volume
stores the identity, reservation journal and private staging files.
The database has a separate persistent volume. Compose runs migrations
before either service starts. The only published port is 127.0.0.1:2359.

The worker needs namespace and mount privileges for Isolate. Its
configuration includes SYS_ADMIN and an AppArmor exception. Restrict the
entire VM to this workload. Inspect host mandatory access controls,
Docker seccomp behavior, cgroup mounts, effective capabilities and worker
ownership on staging before allowing untrusted tasks. If the worker fails
startup, inspect the logs and isolate the VM for review.

## Configuration and recovery

| Setting | Default | Allowed |
| --- | ---: | --- |
| R2P_MAX_CASES | 50 | 1–50 |
| R2P_JOB_SECONDS | 600 | 60–600 |
| R2P_LEASE_SECONDS | 30 | 10–120 |
| R2P_CPU_MAX_SECONDS | 15 | 1–15 |
| R2P_WALL_MAX_SECONDS | 15 | CPU maximum through 15 |
| R2P_MEMORY_MAX_KB | 512000 | 131072–512000 |
| R2P_QUEUE_DEPTH | 100 | 1–1000 |
| R2P_CLIENT_DEPTH | 25 | 1 through queue depth |
| R2P_RETENTION_HOURS | 24 | 1–168 |

The queue and job caps are independent. The worker computes the deadline
from actual case count, requested wall time, preparation budget and sandbox
overhead. Admission may reject a suite below the maximum case count when
its wall budget is too large. The capability response lists each language's
effective defaults and memory minimum.

The worker renews its lease at one-third of the configured interval while
waiting on Isolate. It never extends a job deadline. An unexpected process
exit leaves the reservation journal in place. The restarting worker locks
the installation, waits for the guardian, verifies empty cgroup task lists
and cleans the owned box. An interrupted attempt can be requeued once
after cleanup. Expired or exhausted jobs receive internal_error. Unknown
or active resources remain quarantined. Investigate those before resuming.

## Benchmark

Start with synthetic workloads on an otherwise idle staging VM. Verify
the native memory and CPU controls and run a one-case check before moving
to larger suites. The benchmark requires the machine marker, local Docker
context, private credentials and a matching authenticated stage identity.
It uses only 127.0.0.1:2359, rejects redirects and does not follow proxies.

```bash
bash scripts/staging/smoke
python3 scripts/staging/benchmark.py --language 54 --cases 5 --samples 10 --concurrency 1 --compare
python3 scripts/staging/benchmark.py --language 54 --cases 20 --samples 10 --concurrency 4
```

Exercise IDs 54, 62, 63 and 71 at case counts 1, 5, 20 and 50 when
admitted. The comparison runs one evaluation per case and one evaluation
per suite against the same isolated service, with equivalent source,
inputs and limits. This measures repeated preparation against compile-once.
For a stock Judge0 comparison, run the separate legacy baseline on a
second staging VM with matched resources and the same fixtures. Do not
point a benchmark at a live service.

Reports are private JSON files under deploy/r2p. Each includes synthetic
suite latency, nearest-rank percentiles, throughput, preparation and case
CPU, peak memory, host counters and verification failures. Sample size
must support the percentile being reported. Increase concurrency only
after checking correctness, queue health and resource use. Record native
hardware, kernel, image digests, workload and approved service objectives
before considering any production settings.

## Drain and rollback

Pause upstream traffic, poll to terminal state, then stop the dedicated
project with `bash scripts/staging/manage stop`. This preserves both
named volumes. Back up the staging database before an upgrade. Keep the
previous image tags and deployment configuration. Revert the caller to
the prior engine and preserve evaluation evidence for polling. A rollback
that deletes tables or volumes needs separate authorization.

After a host reboot, verify the staging mounts and recreate them on the
empty dedicated VM before restarting services. The deployment uses
persistent volumes and host-specific mounts. Validate the final restart
procedure on staging before release.


## Recover from the old controller aliases

On cgroup v1, a bind mount of a controller subtree also appears in host
mount discovery as cgroupfs. A runtime selecting that mount as a controller
root looks for `docker/<container-id>` under the staging subtree. A missing
`/run/r2p-staging/cgroups/docker/<container-id>` during OCI creation matches
this failure. Inspect the staging host with
`findmnt -t cgroup -o TARGET,FSROOT,OPTIONS` before and after cleanup.
The updated worker binds each `/sys/fs/cgroup/<controller>/r2p-judge0-staging`
directly at `/r2p-cgroup/<controller>` with private propagation. Docker
must find each source already present. No host controller aliases are needed.

For a failed start on the marked, dedicated staging VM, keep the existing
environment file and named volumes. Run from the updated checkout.

```bash
bash scripts/staging/manage stop
sudo bash scripts/staging/cleanup
sudo bash scripts/staging/prepare
bash scripts/staging/manage start
bash scripts/staging/manage status
bash scripts/staging/smoke
```

Stop and status work even with incomplete mounts. Cleanup can be repeated
after a partial prepare or cleanup. It requires an empty Docker host and
no remaining staging containers. It checks legacy mount identities before
unmounting, refuses active tasks, nested groups and residual sandbox files,
and removes empty directories only. If it refuses, inspect the reported
resource and the worker journal before retrying. Preserve the database,
worker volume, host marker and private environment. Confirm the controller
aliases are absent and the worker environment check passes on the native host.

## Native workload matrix

Run `bash scripts/staging/matrix 3 1` to request three samples at a single
client for each runtime and case count with individual and grouped runs.
The arguments select benchmark samples and client load. The script records
host and sandbox counters in the report and verifies each output. The
authenticated stage identity and host marker must match. The native worker
requires delegated cgroup v1 controllers with memory accounting enabled.
The matrix stops on errors. Keep the first failing report for analysis.

## Versioned release images

Use [the review record](PHASE5_REVIEW.md) for the remaining deployment
checks. The production overlay is a separate release configuration.
`bash scripts/staging/check-config` renders the staging and production
models locally using synthetic environment values.
