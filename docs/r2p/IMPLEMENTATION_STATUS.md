# R2P implementation progress

Updated: 2026-12-28. **In progress. Phases 0–4 implemented. Phase 5 local verification passed. Native qualification is pending.**
The complete 1,081-line implementation plan has been read. All runtime tests use synthetic fixtures in isolated development environments. Production remains untouched.

## Dependency installation follow-up

The owner authorized installation of missing tools. Approved escalation confirmed
the local Docker daemon is accessible (29.1.3, Compose 2.40.3, cgroup v2). The
earlier permission error applies to the restricted shell, not to all available
execution paths. `sudo -n true` requires interactive authentication; no password
was requested and no host package installation or socket permission change made.

Installed official Ubuntu packages into ignored `tmp/r2p-tools` without sudo:
Ruby 3.3.8, RubyGems 3.6.7 and Bundler 2.6.7. `source scripts/dev/r2p-ruby-env`
enables them. Version checks and loading OpenSSL/JSON/YAML passed. Syntax checks
of IsolateJob and SubmissionsController passed; these are not regression tests.
The preflight now finds Ruby/Bundler and reports only missing host Isolate and
unverified cgroup compatibility. Application tests must still use Ruby 2.7.0.

`docker pull judge0/judge0:1.13.1` completed to provide the repository-matched
runtime and Isolate. Its registry manifest has 49 layers, 3.07 GiB compressed.
The original host failed the cgroup check. The VM below resolved that issue.

## Progress

| Phase | State | Evidence / remaining gate |
| --- | --- | --- |
| 0: audit and baseline | Complete | 20 legacy examples passed and five C++ submissions succeeded |
| 1: C++ compile once | Demonstrated | Real Isolate compiler and fresh execution boxes |
| 2: durable API | Demonstrated | Authenticated API, durable PostgreSQL queue, real worker and ordered results |
| 3: language adapters | Demonstrated | Real single-file adapter and syntax tests |
| 4: source ZIP | Demonstrated | Four ZIP fixtures and archive validation tests |
| 5: readiness | In progress | Security fixtures, concurrency tests and local deployment checks |

## Repository audit

- HEAD: `9d2da0a864c8d31ff2effe2606b42e27688664e9` (no tag resolved).
- Branch: `feature/r2p-multi-sandbox-evaluation`; no commits or pushes made.
- Origin: `https://github.com/race2place/r2p-judge0.git`; no upstream remote configured.
- Dockerfile identifies Judge0 CE 1.13.1, compiler image `judge0/compilers:1.4.0`,
  Ruby 2.7.0, Bundler 2.1.4. Lockfile resolves Rails 6.1.7.7.
- Compose specifies PostgreSQL 16.2 and Redis 7.2.4, but Judge0 uses mutable
  `latest`/`latest-dev` tags. Installed runtime versions are **not verified**.
- GPLv3 LICENSE and attribution preserved. README, SECURITY.md, changelog,
  maintainer notes, dependency files, schema, controllers, model validations,
  queue configuration, worker and specs inspected. No applicable AGENTS.md found.
- CHANGELOG ties compiler image 1.4.0 to Judge0 Isolate commit `ad39cc4d`.
  Its deployment instructions use Ubuntu 22.04 with cgroup v1. Current upstream
  Isolate documentation is not proof that this old image supports cgroup v2.

### Existing execution flow and reuse constraints

`SubmissionsController` validates/saves `Submission`, then `IsolateRunner` records
queue state and enqueues `IsolateJob` through ActiveJob/Resque/Redis. PostgreSQL
stores results. Batch creates individual jobs. Save/enqueue is not a transactional
outbox. Queue reconciliation exists in `lib/tasks/run_submissions_in_queue.rake`.
There is no evaluation claim/lease model suitable for reuse unchanged.

`IsolateJob` initializes, compiles, runs, verifies and cleans one box per repetition.
Compiler and program execute inside Isolate through generated bash scripts.
Language records supply recipes; legacy projects may upload compile/run scripts.
New evaluation recipes must not inherit that permission. The new orchestrator
cannot call `perform` repeatedly, because it recompiles each time.

Box ID is `submission.id % 2147483647`, not a leased worker slot. There is no
provably disjoint positive-ID range available to a new allocator under this
formula. Before Phase 1, verify container/cgroup namespaces and either introduce
a common allocator with legacy regression coverage or prove distinct resource
namespaces. A guessed high-numbered range is not safe.

stdin/stdout/stderr and metadata are siblings of the student `box` directory.
Compile and run currently share that box. Cleanup changes ownership, removes
contents, invokes Isolate cleanup and checks directory disappearance. New code
needs checked subprocess results, bounded capture, private validated artifact
export, independent compile/run boxes, and quarantine on uncertain cleanup.

Isolate `TO` maps to TLE, `SG` to a signal-specific runtime error, `RE` to NZEC,
`XX` to internal error. Legacy success compares expected output. There is no
verified dedicated MLE detector in this job; do not infer MLE from a kill signal.
New API must return execution evidence without grading expected answers.

Legacy auth supports constant-time comparison against multiple tokens but becomes
optional when unset, and accepts tokens in parameters. New endpoints must require
header authentication and client-scoped idempotency/retrieval independently.

### Seeded toolchains (not installed-version claims)

| ID | Language | Source | Toolchain path |
| --- | --- | --- | --- |
| 54 | C++ GCC 9.2.0 | main.cpp | /usr/local/gcc-9.2.0/bin/g++ |
| 62 | Java OpenJDK 13.0.1 | Main.java | /usr/local/openjdk13/bin/javac |
| 63 | Node.js 12.14.0 | script.js | /usr/local/node-12.14.0/bin/node |
| 71 | Python 3.8.1 | script.py | /usr/local/python-3.8.1/bin/python3 |

Config code defaults/maxima: CPU 5/15 seconds; wall 10/20 seconds; memory
128000/512000 KB; stack 64000/128000 KB; processes 60/120; file 1024/4096 KB.
These are code defaults, not effective deployment settings. Network defaults off
but legacy requests may enable it. New settings must remain separately namespaced.

### Security review status

The checked-in changelog records the 1.13.1 fixes. Public advisories were consulted:
[CVE-2024-28185](https://github.com/judge0/judge0/security/advisories/GHSA-h9g2-45c8-89cf),
[CVE-2024-28189](https://github.com/judge0/judge0/security/advisories/GHSA-3xpw-36v7-2cmg),
[CVE-2024-29021](https://github.com/judge0/judge0/security/advisories/GHSA-q7vg-26pg-v5hr).
This does not certify the dependency tree, images, configuration or fork as secure.
Review image digests, inherited mounts/privileges, runtime support and dependency
advisories before release. Legacy behavior has not been modified.

## Commands and actual outcomes

| Command / check | Result |
| --- | --- |
| Read plan in full, inspect git status/remotes/HEAD | Completed; existing plan and .serena were untracked |
| `git switch -c feature/r2p-multi-sandbox-evaluation` | Initial read-only .git failure; succeeded with approved escalation |
| `uname -srmo` | Linux 7.0.0-56-generic x86_64 GNU/Linux |
| `stat -fc %T /sys/fs/cgroup` | cgroup2fs |
| Check Ruby, Bundler, Isolate, QEMU, virsh | Not in PATH |
| Check `/dev/kvm` | Not present |
| Docker context / client version | default / 29.1.3 |
| Docker server access | Permission denied on local /var/run/docker.sock; no containers inspected |
| Process privileges | CapEff zero; NoNewPrivs 1 |
| Serena symbol overview | Unavailable because Ruby is missing |
| `bundle exec rspec` | Exit 127: bundle not found; zero tests executed |
| `bash -n scripts/dev/r2p-preflight` | Passed shell syntax validation |
| `bash scripts/dev/r2p-preflight` | Exit 1 as intended: reports missing Ruby, Bundler, Isolate and unverified cgroup v2 |
| `git diff --check` | Passed for tracked changes; new files remain untracked |

Existing spec infrastructure also references rspec-rails, factory_girl,
database_cleaner, shoulda-matchers and codeclimate-test-reporter absent from the
Gemfile/lockfile. `spec/jobs/isolate_job_spec.rb` contains no examples. Restore and
lock a compatible test dependency group in the development environment before
claiming a legacy baseline. Test DB settings share environment variable names
with production; use entirely separate synthetic credentials and databases.

## Development test results

The published Judge0 1.13.1 image has Ruby 2.7.0, Bundler 2.1.4 and
Isolate 1.8.1 at ad39cc4. Its installed Rails dependencies differ from
the checked-out lockfile. Built a separate image with the checkout bundle
and added missing test dependencies. Removed the obsolete CodeClimate
reporter hook. Updated legacy assertions for Rails 6.1 and the API field
selection. The original 20 examples had four outdated response matchers,
then two incorrect serializer expectations. All 20 passed after correction.

The native Docker test failed at /sys/fs/cgroup/memory/box-0. An offline
QEMU VM with Ubuntu 22.04 kernel 5.15.0-217-generic and cgroup v1 ran the
real smoke test with an explicit 64000 KB stack limit. It returned exit 0,
CPU 0.028s, wall 0.035s and 232 KB peak cgroup memory. The box disappeared.
The initial run omitted the stack bound and triggered signal 11.

- `bash scripts/dev/r2p-spec` passed 25 examples, zero failures.
- `bash scripts/dev/r2p-vm scripts/dev/r2p-baseline` passed five legacy
  C++ submissions. The first request needed explicit base64_encoded=false.
- `bash scripts/dev/r2p-vm scripts/dev/r2p-cpp` passed one preparation and
  five normal runs, one preparation and six mixed runs, and one failed
  preparation with zero runs. Verified fresh files, static state, CPU and
  wall timeouts, abort, bounded output, later cases and cleanup.
- See [benchmark](BENCHMARK.md) for measurements and limits.

The new worker uses a dedicated VM with a single locked slot, a 64 MiB
tmpfs and independent cgroups. A persistent busy marker quarantines an
uncertain slot. PostgreSQL provides the durable queue directly with row
locks, avoiding a separate Redis enqueue transaction. Expired leases
finalize as internal errors. New execution requires a dedicated worker
hierarchy. Shared-host concurrency and automatic recovery remain unverified.


## Phases 2–5

The API is disabled by default. Its header credential is X-R2P-Token.
The local VM integration command
`bash scripts/dev/r2p-vm scripts/dev/r2p-baseline api` passed with five
ordered C++ results, one successful compilation and correct decoded output.
See [sample response](sample-response.json). This used Rails integration
requests in the guest, with the real database and worker.

- `bash scripts/dev/r2p-spec` passed 29 examples, including four concurrent
  same-key admissions and competing claims, client scoping, conflict,
  backpressure, recovery, and archive rejection.
- `bash scripts/dev/r2p-vm scripts/dev/r2p-cpp adapters` passed Java,
  Python and Node with one preparation, two executions and syntax failures.
  Java required a separate budget and limited JVM tiered compilation under
  software emulation. Binary class files must be opened in binary mode.
- `bash scripts/dev/r2p-vm scripts/dev/r2p-cpp zip` passed two executions per
  language with multi-file source and local imports.
- `bash scripts/dev/r2p-vm scripts/dev/r2p-cpp security` passed the cgroup
  OOM, network, descendant, binary output, stderr and fake-status fixtures.
  The memory verdict uses the trusted cg-oom-killed metadata field.
- `bash scripts/dev/r2p-vm scripts/dev/r2p-cpp suite` passed 20 inputs with
  a one-case function driver, one compilation, one timeout at case five
  and 19 successful cases. Total CPU was 3.717 seconds with a one-second
  per-case limit.

The acceptance record below supersedes earlier development checkpoints. Native load and deployment qualification are pending. The original API and worker
use the legacy paths. The guest setup is development-only.

The HTTP development service passed `python3 scripts/dev/r2p-http-check`
on localhost port 2359. ZIP upload, duplicate retry and both ordered outputs
passed in 3.981 seconds. The guest needed a return route via 10.0.2.2 for
Docker forwarding. QEMU restricted networking remains enabled.

The original concurrency spec intermittently triggered circular autoloading.
Preloading models and joining every thread resolved the race. The final suite
run passed 29 examples with zero failures. The additional failure fixture
`bash scripts/dev/r2p-vm scripts/dev/r2p-cpp failures` passed the compiler
timeout and missing artifact checks, including quarantine after failed export.

The interruption fixture killed the test worker after the first case and
verified a clean box and refusal to reuse its reservation. This exercises
the gap between cases. A worker killed during a live sandbox still needs
dedicated guest replacement. The body-size middleware now rejects large
requests before Rails parameter parsing. The suite passed 31 examples.


## Acceptance coverage and release status

The development branch contains the migration, worker, API, language
adapters, archive validator, configuration, local VM setup and benchmarks.
The current suite passed 35 examples with zero failures. See the
[API](API.md), [local setup](LOCAL_SETUP.md), [security notes](SECURITY_AND_LIMITS.md)
and [benchmark](BENCHMARK.md).

| Plan checks | Evidence |
| --- | --- |
| T01, T03–T05, T07–T12, T29–T31 | Real Isolate fixtures and compile invocation counts |
| T06, T13–T18 | Real guest OOM, child teardown, network, output and input tests |
| T19–T23, T34 | Rails request and PostgreSQL concurrency tests |
| T24, T25, T32 | Partial. Expired leases, live interruption, bounded retry, quarantine, cleanup and missing artifact tested |
| T27, T28 | Four ZIP fixtures and malformed archive tests |
| T33 | Existing 20 specs, five legacy submissions and two real batch jobs passed |
| T35 | Partial. Bounded four-client burst, admission rejection and single samples for each runtime and case count |
| T02 | Example grader verified 100% and 80% against the saved response |
| T26 | Separate guest runs passed. Shared hierarchy unsupported |

This implementation requires an exclusive Isolate hierarchy per worker.
A clean sandbox is verified before reuse. Uncertain cleanup quarantines
the worker. The release gate remains open until recovery, production security review
and representative load validation are complete. No production deployment was performed.

The pinned build command `bash scripts/dev/r2p-prepare-vm` passed using
the existing base disks. It rebuilt both images and the guest dependency
disk. The legacy batch test `bash scripts/dev/r2p-vm scripts/dev/r2p-baseline batch`
passed both submissions and batch polling. Two new 20-case requests passed
while the legacy VM was starting. A second offline 20-case driver also
passed. These checks use distinct VM kernels. They do not establish that
the legacy and new workers can share an Isolate hierarchy.

The rebuilt localhost service passed the authenticated health and HTTP ZIP
checks. The final duplicate retry and two outputs completed in 3.854 seconds.
The API guide's partial-credit example was tested against the saved five-case
response with all answers correct and with one wrong answer. It returned
100% and 80% respectively. The local Compose service remains available on
127.0.0.1:2359. See the local setup for the project-specific stop command.

The implementation remains on feature/r2p-multi-sandbox-evaluation as
uncommitted working tree changes. The remaining release requirements are
automatic recovery from a crash during a live sandbox, representative
security and load review and a matched baseline. The current failure policy quarantines uncertain boxes
and returns internal_error for expired leases.


## Final retry and interruption tests

The 35-example RSpec suite passed with zero failures. The retry fixture
`bash scripts/dev/r2p-vm scripts/dev/r2p-baseline retry` injected SQLSTATE
40001 on the second result write. The first attempt was cleared and requeued
after cleanup. The second attempt returned five correct results, with no
duplicates. The first version unwound the reservation before clearing the
slot. The corrected version stops case iteration and releases the slot
before retrying. Only serialization failures and deadlocks qualify, with
at most two attempts.

The live fixture `bash scripts/dev/r2p-vm scripts/dev/r2p-cpp live` observed
a runtime marker under guest supervision, then killed the worker during
execution. The cgroup tasks list became empty and the busy marker remained.
The guest was discarded. The output confirms bounded termination for this
fixture. Automatic reclamation of a dirty guest and recovery of a running
job across an actual restart still need validation.

The local HTTP instance was refreshed after the retry change. The retry
integration used the current checkout directly in a fresh VM.

The refreshed service passed the final authenticated health check and
two-case ZIP submission, duplicate retry, and polling in 4.934 seconds.
The live test environment is the disposable local Compose project only.


## Phase 5 development checkpoint

See the [Phase 5 review](PHASE5_REVIEW.md) and [native staging instructions](NATIVE_STAGING.md).
The dedicated worker now has a renewable database lease, monotonic per-attempt
deadline, attempt fencing, startup journal and an exclusive owner lock. The
live kill and replacement fixture passed, including fresh execution on the
cleaned slot. PostgreSQL restart replay passed with five ordered responses
from the second attempt. Deadline interruption, heartbeat, restricted devices,
unknown marker and symlink quarantine passed. The final Rails run reported
40 examples and zero failures. Seven configured cases passed and the eighth
was rejected. The 1, 7, 20 and 50 case trace verified one preparation per suite.
The security and all four ZIP and single-file fixtures passed.

Release builds run in production Rails mode with a pinned base and locked
bundle. The isolated image check booted both targets, migrated PostgreSQL,
tested the authenticated capability route and rejected /submissions. The
read-only Puma health check passed. The Compose models for staging and a
separate digest-based release project render locally. Native cgroup v1
startup, kernel qualification and capacity measurements require the dedicated
staging host. All production throughput and concurrency decisions remain open.

Local release candidate `phase5-rc1` built both image targets and passed
`bash scripts/staging/verify phase5-rc1` with disposable PostgreSQL.
The five Python staging tests passed with
`python3 -B -m unittest discover -s scripts/staging -p 'test_*.py'`.

## Staging worker scaling

The [worker scaling guide](WORKER_SCALING.md) covers the explicit 1, 2,
4 and 6 worker layouts, lifecycle, capacity checks and measurement procedure.
PostgreSQL remains the queue. The existing admission, attempt fencing and
case ordering are shared across slots. Claims now record database time and
a partial unique index enforces one running evaluation per worker identity.

Local verification used a disposable test database and isolated containers.

* 41 Rails examples passed, including six concurrent owners, stale writes,
  partial-attempt recovery, deadlines and duplicate request admission.
* 21 staging tests passed. They cover isolation probe failures, prepared
  layout validation, duplicated replicas, partial cleanup and busy slots.
  Compose rendered all four layouts and the separate release overlay.
* Under umask 077, both scale-rc1 images built. The disposable database
  migrated and the non-root image checks verified slot 5, the six-box
  configuration, restricted API and authenticated health.
* Six concurrent PostgreSQL clients claimed 60 synthetic rows once each.
  The telemetry dry run observed six owners, zero retries, zero deadlocks
  and zero sampled waits. A separate advisory-lock control recorded one
  blocked backend and one ungranted lock. These exercise measurement code
  and queue primitives. They do not establish native execution capacity.
* The worker image compiled the isolation fixture and ran the artifact in
  two fresh directories. Reusing the first directory failed as intended.

Native multi-worker sandbox execution, real controller checks, staging crash
drills and the comparative performance series need the marked v1 staging
host. The default remains one. No production sizing change has been made.
