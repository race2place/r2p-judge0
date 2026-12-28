# Execution controls and remaining risks

The evaluation worker runs in an exclusive guest with its own cgroup v1
hierarchy. The worker uses a single slot with an advisory file lock and a
busy marker. Isolate initializes and cleans the slot for every invocation.
The worker verifies that the box and all three cgroup directories are gone.
An unexpected failure leaves the marker set. A replacement worker verifies ownership and cleanup before reuse. The marker does not authorize a cleanup of
another worker's resources.

The worker never stages all inputs together. The compiler receives only the
source files. Runtime inputs use a private external file descriptor. Output
pipes capture at most 64 KiB per stream plus one byte to detect overflow.
The guest mounts a dedicated 64 MiB tmpfs for the Isolate root with a
4096-inode cap. The per-file limit is 8192 KiB. Compile artifacts are read
as bytes in the worker process and copied into each fresh box. The worker
checks regular-file type, link count, size, binary signature and permitted
names. It never executes artifacts outside Isolate.

CPU timing and memory accounting use cgroups. Stack is 64000 KiB. C++
and interpreter cases allow 16 processes or threads. Java allows 64.
The compiler budget is 15 CPU seconds, 30 wall seconds, 512000 KiB and
32 processes, with 45 CPU seconds, 60 wall seconds and 64 processes for
Java. JVM and Node heap caps are approximately half the memory budget.
No network sharing flag is passed. The sandbox uses a fixed environment
and fixed commands. Only the verified cgroup OOM marker produces a memory
verdict. Timeouts use TO, runtime failures use RE and SG, and excess output
uses observed bytes. Unknown metadata and sandbox errors fail the attempt.

Each claim has a database lease, a monotonic execution deadline and a
fenced attempt. Recovery uses the durable worker identity, a slot journal
and an exclusive lock. A live guardian prevents replacement during a run.
The restarted worker verifies cgroup task lists before cleaning its own
sandbox. Ambiguous ownership or active resources block further execution.
See [Phase 5 review](PHASE5_REVIEW.md) for tested behavior.

The development image contains historical compilers and a setuid Isolate.
The dedicated guest is a required deployment boundary for this implementation.
A shared host with stock workers can collide on box ID 0. The full security
review must include guest device mounts, permitted runtime files, descendant
teardown, storage saturation, interrupted cleanup and dependency advisories.
