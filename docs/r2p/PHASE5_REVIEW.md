# Phase 5 release evidence

The development checks used synthetic data and disposable snapshots. A separate
native cgroup v1 installation must provide the deployment and capacity evidence.
The production service is outside this procedure.

## Recovery and isolation

| Failure | Verified behavior |
| --- | --- |
| Worker killed during active execution | A guardian keeps the reservation until the previous command exits. The replacement verifies empty task lists and removes the owned box, then runs fresh code. |
| Worker killed after writing a case | The replacement locks its installation, clears partial evidence, reclaims the row once, and returns five correct ordered results under attempt two. |
| Stale writer | PostgreSQL locks each write and checks the attempt, running state, database lease and deadline. An earlier attempt loses write access. |
| Deadline during execution | The runner interrupts the command, reports an infrastructure failure and reserves cleanup time. The next supervised run succeeds. |
| Ownership uncertainty | A malformed marker and a symlink in the attempt path both prevent reuse. |
| Host resource limits | The real guest verified OOM accounting, descendant cleanup, output bounds, blocked network access and restricted devices. |
| Route exposure | The release API accepts evaluation routes only. The API image drops the Isolate setuid bit. The legacy route check returns 404. |

A 30-second lease renews at one-third of its interval. The SQL clock controls
lease ownership. A monotonic clock governs the attempt watchdog. The admission
calculation allocates 30 seconds for preparation, or 60 for Java, plus five
seconds for each box and the requested wall limit for every case. The hard
cap defaults to 600 seconds. The second attempt uses a fresh preparation.
A failed second attempt or an expired unowned lease terminates with
internal_error. A failed or interrupted infrastructure attempt cannot produce
a successful student verdict. Repeated starts use the same private worker
identity on the persistent volume. The supervisor drains on TERM and INT.

## Resource policy and regression checks

The Rails suite passed 40 examples including admission, request ownership,
concurrent retries, clean retry, stale writes, budgets and the legacy endpoints.
The VM measured exactly one preparation and the expected execution count for
1, 7, 20 and 50 C++ inputs. A separate seven-case run applied overrides of
1 CPU second, 3 wall seconds and 196608 KiB. Its eighth case was rejected.
The validation suite checks both language minimums and published upper bounds.

From the checkout, run each command against an isolated development VM.

```bash
bash scripts/dev/r2p-spec
bash scripts/dev/r2p-vm scripts/dev/r2p-baseline restart
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp live
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp deadline
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp guards
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp counts
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp policy
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp security
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp zip
bash scripts/dev/r2p-vm scripts/dev/r2p-cpp
python3 -B scripts/staging/test_benchmark.py
bash scripts/staging/check-config
```

## Security review

The pinned upstream release addresses CVE-2024-28185, CVE-2024-28189
and CVE-2024-29021. The evaluation-only middleware rejects legacy
submissions before dispatch. The runtime bind-mounts only four trusted
device nodes and a scratch filesystem bounded by bytes and inodes. Only the
Isolate parent receives the external metadata path. Artifacts are validated
as regular files with a single link and bounded sizes. The worker creates
a fresh box per input, sets fixed commands, and supplies just that input.
The Docker build context excludes local secrets, test fixtures and the VM.

The historical runtime and its toolchains require a security refresh.
Rails 6.1 reached end of maintenance on October 1, 2024. The worker needs
mount and namespace privileges. Use an exclusive staging kernel and
obtain a dependency and image vulnerability review plus a native sandbox
acceptance run before release. A privileged worker, shared Docker socket,
or shared production cgroup tree would invalidate this review.

- [Judge0 1.13.1 release and security fixes](https://github.com/judge0/judge0/releases/tag/v1.13.1)
- [Rails maintenance announcement](https://rubyonrails.org/2024/10/15/new-maintenance-policy-and-eol-annouments)

## Native qualification and rollback

Use the [native staging instructions](NATIVE_STAGING.md) on a dedicated
cgroup v1 machine. Check heartbeat, authenticated health, device ownership,
empty task lists, artifact cleanup, CPU and memory limits and output order
on that host. Test a worker restart with staging-only fixtures. Record
effective limits and the image identifiers in every benchmark report.
Native benchmark reports determine capacity decisions. The offline guest
measurements describe functional behavior only.

The production overlay in deploy/r2p/production.yml requires an independent
project, port, credentials, release mount root and three immutable image
references. It clears the staging identifier. Render the combined model
with the check-config script. Review the staging image digests and database
backup before promoting an image. Drain callers, preserve polling and
backups, and restore the prior versioned image set if an upgrade fails.
