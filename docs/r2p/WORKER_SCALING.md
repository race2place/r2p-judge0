# Measuring native staging workers

The single-worker default keeps the existing PostgreSQL queue, compilation
pipeline and named worker volume. Use a new versioned image for both targets.
The worker needs the six-box Isolate configuration and the database needs the
claim timestamp and unique running-owner index. The build normalizes directory
traversal and application file readability inside the image, even for a
private checkout. Keep the source checkout and real settings private.

## Select the staging layout

Follow [native staging](NATIVE_STAGING.md) on the marked, empty, dedicated
host. Choose the count during preparation. This example prepares two slots.

```bash
bash scripts/staging/check-config
sudo bash scripts/staging/prepare 2
bash scripts/staging/manage start
bash scripts/staging/manage status
bash scripts/staging/smoke
bash scripts/staging/scaling 2 12
```

For a controlled change, drain submissions first. Check the authenticated
health endpoint for zero queued and running jobs. Stop the staging project,
clean the empty host layout and prepare the next count. This preserves the
database and per-slot recovery volumes. Use the same image tag, settings,
test inputs and hardware at every count. Avoid changing counts during a job
or during crash recovery. A stopped slot can recover its own journal when
it comes back. Inspect any cleanup refusal before proceeding.

```bash
bash scripts/staging/manage stop
sudo bash scripts/staging/cleanup
sudo bash scripts/staging/prepare 4
bash scripts/staging/manage start
bash scripts/staging/smoke
bash scripts/staging/scaling 4 12
```

Repeat for 1, 2, 4 and 6. Check capacity before each run. Allow up to 2 GiB
and 256 processes per worker plus a separate 64 MiB sandbox tmpfs per
slot. Budget for PostgreSQL, the API, OS, compilation peaks, private Docker
volumes and concurrent case memory, and verify host and controller headroom.
These are experimental layouts. The release overlay remains single-worker.

| Prepared count | Compose services | Isolate box IDs |
| --- | --- | --- |
| 1 | worker | 0 |
| 2 | worker, worker2 | 0–1 |
| 4 | worker through worker4 | 0–3 |
| 6 | worker through worker6 | 0–5 |

The root-owned count in `/run/r2p-staging/workers` selects the service model.
Use `manage` for the full lifecycle. Compose replica scaling would share
the worker's recovery volume and binds. Render a layout without starting it
with `python3 scripts/staging/layout.py 6`. The generated services inherit
the same image, security options, read-only root, private temporary mounts,
process and memory ceilings, health checks and internal-only network.
Only the approved device mounts are shared read-only. Each slot has:

* A dedicated named state volume containing its persistent random identity,
  supervisor lock, reservation journal and attempt directories. Slot zero
  retains the original volume. Never clone one worker's state into another.
* A separate scratch tmpfs, namespace and box ID. A job compiles once and
  copies its own artifacts to fresh boxes serially, one per test. Limits,
  output accounting and verdict rules apply independently in each worker.
* A distinct leaf in each v1 controller. Slot zero keeps the original staging
  paths. Later slots append a dash and the zero-based slot number to each
  controller leaf and scratch path. Writable roots must be distinct. Each
  worker sees its own leaves under the same internal paths. No host aliases
  are created. The controller parents stay outside the worker.

PostgreSQL serializes idempotent admission and workers select queued rows
with FOR UPDATE SKIP LOCKED. A partial unique index prevents two running
rows for one non-null worker identity. Fenced updates reject old attempts.
Only the journal owner requeues after verified local cleanup. Expired work
without that verification is finalized as an infrastructure error. Drain
before migrating an older installation and inspect any duplicate running
identities before retrying a failed migration. Keep background Judge0
submission workers separate from this staging database.

## Native measurement

The supplied native baseline was 2.689 s for 20 C++ cases, 17.482 s with
individual compilations, 5.77 s average with four clients, 6–8% host CPU and
zero evaluation errors. Treat these as prior observations. Re-run the
one-worker baseline with the new telemetry for a comparable series.

`scaling` checks the existing stage and requests C++ suites of 20 cases
at 1, 2, 4 and 6 simultaneous clients. Its first argument must match the
prepared layout. The second is the total suite count per load, default 12.
It never changes worker count. To repeat the compilation comparison use
`python3 scripts/staging/benchmark.py --workers 2 --language 54 --cases 20 --concurrency 4 --samples 12 --compare`.
Use the existing matrix for additional runtimes and case counts.

Private JSON reports include the actual worker count, suite throughput,
wall latency, output checks and host resource samples. The queue section
uses the PostgreSQL clock at admission and latest claim for the exact
request IDs. It records mean, p50, p95 and p99 milliseconds, distinct owners
and retries. A retried request includes the interrupted attempt in its
admission-to-last-claim interval. Admission lock wait before row creation
is reflected in client latency. The queue metric includes the case insert
transaction, idle polling delay and time awaiting a free worker.

PostgreSQL samples include waiting backends, ungranted locks, connections,
queued/running counts, active time, buffer hits, blocks read, temporary file
bytes, transaction counters and deadlocks. Docker stats capture database
CPU, memory and block I/O. These are database-wide deltas including observer
traffic on a dedicated, idle stage. Short waits can fall between samples.
Inspect errors, retries, saturation, host memory headroom and queue tails
together. Reject incomplete reports. Repeat runs before choosing a worker
count. The scripts do not select a production setting or alter a server.

### Isolation and recovery checks

Before load, `manage start` compares the device and inode numbers of each
host scratch mount and controller leaf with the corresponding paths inside
the worker. It checks the configured box ID and unique journal identities.
A failed check requires stopping the staging project and inspecting the
reported slot. Keep the API restricted to localhost during qualification.

The scaling script first runs twice as many seven-case C++ suites as slots
with one concurrent client per slot. Each compilation embeds a random
request-specific constant. Every case must print that constant with its
answer and exclusively create the same marker filename in its own box.
Reused case directories, swapped artifacts, incorrect ordering, missing
worker participation or retries invalidate that probe. Keep this report
separate from the timing series.

For a controlled recovery drill on the identified staging host, use only
synthetic requests. Record two or more running owners and their attempts.
Interrupt one worker during a case and restart that same slot with its
existing volume and mounts. Check the journal and controller cleanup before
the retry, verify that the first attempt cannot publish further results,
and verify the other owners complete without retry or changed output.
Require one final ordered result per input. Repeat with an expired deadline
and check for a terminal infrastructure error. Run the isolation probe
again on the recovered layout before collecting comparison data.
