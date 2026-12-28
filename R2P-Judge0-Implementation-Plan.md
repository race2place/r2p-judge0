# R2P-Judge0 — Compile Once, Multi-Sandbox Evaluation Engine
## Implementation specification and handoff for Codex

**Project:** Race2Place (R2P)<br>
**Target repository:** a separate fork of the official Judge0 repository, proposed name `race2place/R2P-Judge0`<br>
**Status:** Implementation plan; not implemented or benchmarked yet<br>
**Prepared for:** Codex working in the locally cloned Judge0 repository<br>
**Primary objective:** Reduce compilation-server workload without sacrificing secure, independent test-case evaluation and accurate partial marking.

---

## 0. Instructions to Codex — read this first

You are working on the **customized Judge0 repository**, not the R2P Next.js application repository.

Read this entire plan before changing code. Then inspect the actual checked-out repository, its `AGENTS.md` (and nested instructions), README, license, dependencies, Docker/build configuration, database models, controllers, jobs, tests, and Isolate integration. The actual repository version is authoritative. File names and service boundaries suggested here are a proposed design, not claims that these files already exist.

Your task is to **implement the feature**, not only explain it or generate another plan.

1. Start with an audit and record the actual version, commit, architecture and existing hooks.
2. Implement the smallest safe working vertical slice (C++ single-file, multiple independently isolated test cases).
3. Add the complete API, lifecycle handling, supported languages, multi-file ZIP support, observability, tests and local deployment documentation in the order described below.
4. Run existing and new tests. Run real Linux/Isolate integration tests on a supported development environment; mocks alone are insufficient.
5. Keep the existing Judge0 API and submission behavior backward compatible.
6. Do not change, deploy to, connect to, or delete anything on the live university production server. Do not use production databases, Redis credentials, real candidate submissions or hidden exam data for testing.
7. Use a new feature branch in the fork. Preserve existing work and do not force-push, reset user changes, commit secrets, or change unrelated features. Do not push or deploy automatically without the owner's instruction.
8. Follow the checked-out project's coding style and dependency management. Prefer small, reviewable changes and use existing reliable primitives rather than rewriting the sandbox engine.
9. Maintain a progress file inside the repository (e.g. `docs/r2p/IMPLEMENTATION_STATUS.md`) recording decisions, completed items, exact tests and commands run, known limitations and next steps. If a repository-specific instruction provides a different location, use it.
10. If an assumption is invalid, document the actual finding and adapt the implementation without weakening the security or correctness requirements. If a safe requirement cannot be met with current Isolate/container configuration, stop that feature and report the blocker instead of silently substituting a shared sandbox.
11. Avoid claiming success for tests you did not run. Do not promise a particular speedup or production capacity without measured results.

**Required final handoff:** working code in this Judge0 repository, migrations, tests, a local Docker-based test setup, API documentation/examples, a baseline-vs-new benchmark report, and a clear integration contract for the R2P team. See the completion checklist in Section 17.

---

## 1. Product context and the problem

R2P is an online university assessment platform built with Next.js/Node.js. It uses a self-hosted Judge0 service to compile and run student programming solutions. It must support many students clicking Run or Submit during examinations.

### Current execution model

For a question with 20 test cases, sending one independent Judge0 submission per case typically recompiles the same C++/Java solution 20 times.

```text
Test case 1  -> Compile -> Execute -> Result
Test case 2  -> Compile -> Execute -> Result
...
Test case 20 -> Compile -> Execute -> Result
```

For 500 students and 20 cases per Submit action, this means 10,000 evaluation submissions, 10,000 compile operations (for compiled languages), and 10,000 program executions. A native Judge0 batch HTTP request can reduce request overhead, but its individual submissions still execute through the normal workflow.

### Selected architecture

**Compile Once + Multi-Sandbox Execution**, with the trusted execution controller outside all student-code sandboxes.

```text
One student + one question + one Run/Submit
                      |
                 One evaluation job
                      |
            Prepare / compile once
                      |
             Protected artifact
                      |
       +--------------+--------------+
       |              |              |
   Fresh sandbox  Fresh sandbox  Fresh sandbox
      Case 1         Case 2         Case N
       |              |              |
       +--------------+--------------+
                      |
           Trusted result collection
                      |
             Return per-case results
```

By default, cases run sequentially within an evaluation. The diagram shows separate isolation boundaries, not a promise of parallel execution.

For the same 500 students, the new engine creates 500 evaluation jobs and 500 compilation operations, while still performing 10,000 independent case executions. It removes **95% of repeated compilation and job count in this example**, not necessarily 95% of total CPU load.

### Why this architecture was selected

- Avoid compiling identical source for every test case.
- Preserve existing standard input/output problems.
- Support function-based questions without requiring a single-process test loop.
- Continue after Wrong Answer, Timeout, Runtime Error or Memory Limit Exceeded.
- Prevent one test case from influencing another through mutable files, processes or program state.
- Do not place all hidden inputs or grading files in a shared student sandbox.
- Keep expected answers and marks in R2P.
- Keep compiler/runner resource consumption bounded.
- Provide an execution foundation that can be extended for future question types.

### Explicitly rejected as the primary exam engine

- A separate recompiling Judge0 submission for every test case.
- A ZIP containing every test case, expected answer and a grading script running inside one shared student sandbox.
- A single generated main function looping over all cases inside one process.
- An automatic same-process-to-fresh-process hybrid fallback that changes grading semantics after a failure.
- Thread-only timeout mechanisms.
- Running student code on the host, in the Rails process, or in the R2P application process.

These alternatives may be useful for other use cases, but they do not satisfy all of R2P's examination requirements.

---

## 2. Repository boundaries and deployment

### Development repositories

```text
~/Projects/
├── R2P/                  # Existing Next.js / Node.js application
└── R2P-Judge0/           # Independent Judge0 fork (this project)
```

Do not nest the Judge0 repository inside R2P. Both are independent Git repositories/services.

| Responsibility | R2P application | R2P-Judge0 |
|---|---|---|
| Users, exams, authentication, question authoring | Yes | No |
| Visible/hidden cases, expected outputs and scores | Yes | No |
| Auto starter code and single-case driver generation | Yes | No |
| Evaluation API client and student-facing results | Yes | API provider |
| Compiler and language runtime selection | Request/configure | Enforce |
| Compile or prepare once per evaluation attempt | No | Yes |
| Fresh sandbox per case | No | Yes |
| CPU, memory, wall time, process and output limits | Request allowed values | Validate and enforce |
| Trusted case-level execution status and metrics | Consume | Produce |
| Compare expected and actual output; final marks | Yes | No |
| Worker queue, artifact storage and cleanup | Integration only | Yes |

This plan implements the **right-hand column**. Do not try to implement R2P's admin UI, database schema, driver generator or exam logic in this repository. Document how the existing R2P application must integrate later.

There are two different controllers:

- **API controller:** handles input validation, service authentication, job creation and status retrieval.
- **Execution controller:** trusted worker-side orchestration; manages compilation, artifacts, individual sandboxes, statuses and cleanup. It does not run in a student's sandbox.

### Development and deployment rules

- Base the fork on a supported, security-reviewed version compatible with the installation. Do not assume the live instance uses the same commit as upstream master.
- Before implementation, record `git rev-parse HEAD`, `git remote -v`, Git tag/version, Judge0 CE versus other edition, worker/job framework, image versions, Ruby/Rails and DB versions, Isolate version, cgroup mode and Linux host requirements.
- Example local branch: `feature/r2p-multi-sandbox-evaluation`.
- Preserve upstream license and attribution; inspect actual licensing and comply with applicable redistribution obligations.
- Maintain an upstream remote and document how to review and merge future security patches.
- Develop on local Linux or a dedicated test VM using the supported Docker/Isolate configuration. Do not assume a generic Docker host or non-Linux environment can run Isolate correctly.
- Keep existing production Judge0 (historically port 2358) untouched. A separate development instance may bind to localhost:2359, if available. Use distinct Compose project names, ports, networks, DB, Redis, volumes, credentials and worker box-ID allocations. Prefer a separate VM for real sandbox and load testing; verify that processes, cgroups and Isolate box paths cannot collide even with root/container configurations.
- Never expose the test service publicly by default. Do not deploy directly to production, stop existing containers, change firewall/kernel settings blindly, delete volumes, or run destructive migrations.
- Production cutover, scaling and rollback are separate operational steps requiring approval and successful validation.

---

## 3. Verify upstream implementation before coding

Inspect the following, using actual version-specific paths:

- Judge0 CE API docs: https://ce.judge0.com/
- Upstream repository and releases: https://github.com/judge0/judge0
- Upstream worker reference (master; inspect equivalent in the checked-out version): https://github.com/judge0/judge0/blob/master/app/jobs/isolate_job.rb
- Configuration reference: https://github.com/judge0/judge0/blob/master/judge0.conf
- Isolate documentation: https://github.com/ioi/isolate/blob/master/isolate.1.txt

The reviewed upstream documentation describes ordinary single-file and ZIP-based multi-file submissions. The standard multi-file path uses additional files with compile/run scripts, rather than a native compile-once API for N separately isolated cases. The reviewed worker includes sandbox-backed compilation, program execution, metadata reading and cleanup. Isolate documents initializing a box, populating it, running a program and cleaning it up; simultaneous boxes need noncolliding IDs.

Audit and document the actual implementation:

- How are normal submissions persisted, enqueued, processed and retried?
- How are `language_id`, compile/run recipes and compiler flags resolved?
- How are Isolate boxes allocated per worker, initialized, reused and cleaned?
- What are the cgroup, namespace, mount, input/output and metadata semantics?
- How are compile and execution limits applied? Which default and maximum configuration values are available?
- What exactly is classified as Time Limit Exceeded, Memory Limit Exceeded, output/file-limit failure, Runtime Error and internal sandbox errors in this version?
- How do Docker containers, host/kernel, workers and cgroups cooperate?
- Is the checked-out version patched against known relevant vulnerabilities? Review applicable upstream advisories before release.
- How can existing primitives be reused without exposing new attack surfaces or changing legacy routes?

If compilation currently relies on a submission-specific work directory, plan a narrowly scoped extraction/refactor. Define the boundaries first; do not simply call the old whole-submission job N times, since it would compile N times.

---

## 4. Scope, interfaces and suggested structure

### In scope for this repository

- New authenticated asynchronous multi-test-case evaluation API.
- One evaluation request and one queued evaluation job per Run/Submit action.
- Compile/prepare once for each evaluation attempt.
- Separately isolated execution for each requested case; continue after contestant-caused per-case failure.
- Language adapters for C++, Java, Python 3 and JavaScript (Node.js).
- Standard one-case STDIN/STDOUT programs and already-generated one-case function drivers.
- Safe server-selected build/run recipes, plus ZIP input for multi-file code.
- Trusted result collection, resource limits, metrics, fairness, retention and cleanup.
- Tests, local deployment, benchmark and integration documentation.

### Out of scope for now

- SQL execution and database provisioning (future adapter; do not claim SQL works automatically).
- Interactive or multi-step design problems, custom judging plugins, externally fetched dependencies, arbitrary shell scripts/build commands, arbitrary compiler options, GPU support and Internet access for submissions.
- Cross-evaluation compiled artifact cache. Reuse occurs within one evaluation only. Consider a versioned, bounded cache later only with explicit isolation and benchmark evidence.
- Changes to R2P frontend or exam database.

### Suggested design

Adapt to existing Rails/job conventions rather than enforcing these literal filenames.

```text
app/
  controllers/
    evaluations_controller.rb         # New API boundary
  jobs/
    multi_testcase_job.rb             # Evaluation job
  models/
    evaluation.rb
    evaluation_case.rb
  services/
    r2p/
      evaluation_runner.rb           # Trusted orchestration
      compilation_service.rb
      artifact_store.rb
      sandbox_service.rb
      box_allocator.rb
      output_capture.rb
      limit_policy.rb
      result_mapper.rb
      archive_validator.rb
      languages/
        cpp.rb
        java.rb
        python.rb
        javascript.rb
config/
  routes.rb
db/
  migrate/
test/ or spec/
docs/
  r2p/
    API.md
    IMPLEMENTATION_STATUS.md
    LOCAL_SETUP.md
    BENCHMARK.md
    SECURITY_AND_LIMITS.md
```

Reuse the upstream isolation mechanism and reliable metadata handling. Do not implement a new sandbox via raw shell scripts, `fork()` alone, `timeout` alone, or Docker-per-test workarounds unless explicitly reviewed as a new architecture.

Define a narrow language adapter contract that supports:

- `prepare(source_bundle, compile_limits)` -> artifact or typed preparation failure.
- `runtime_recipe(artifact)` -> trusted executable plus fixed arguments.
- `run_case(artifact, stdin, run_limits)` -> trusted case result through the common sandbox service.
- `cleanup(artifact)` -> idempotent temporary storage cleanup.

Future SQL support can use engine-specific prepare/run/cleanup over independent disposable database state, but needs its own security and result-table semantics. Keep the orchestration extensible; do not implement speculative SQL code in this milestone.

---

## 5. API contract (version 1)

This is a **new custom API**, deliberately separate from existing `/submissions` routes. The exact paths below are proposed as the integration contract; preserve these unless there is a demonstrated conflict and document changes.

### 5.1 Discover supported languages and limits

Keep existing `/languages`, `/config_info`, `/version` behavior. Add an authenticated endpoint `GET /evaluations/capabilities` returning the enabled language IDs and versions, supported input modes, schema version and effective resource/payload bounds for this engine.

Use the actual language IDs from this deployment; validate against an allowlist for the four supported languages. Do not hardcode guessed language IDs for R2P. Generic stock multi-file language ID 89 is not the custom engine's real language selector.

### 5.2 Create an evaluation

```http
POST /evaluations
Content-Type: application/json
X-Auth-Token: <server-side R2P credential>
```

Use a verified existing Judge0 authentication mechanism if appropriate. Otherwise implement a dedicated configured service credential (constant-time validation, rotation support and no logging). The header name shown is an example; document the final actual auth mechanism. Enforce authentication for all new routes even if legacy routes are configured differently.

Example **single-file** request (the language ID is illustrative: use capability discovery):

```json
{
  "schema_version": 1,
  "request_id": "r2p-test-attempt-001",
  "mode": "submit",
  "language_id": 54,
  "source_code": "#include <iostream>\nint main(){int a,b; std::cin >> a >> b; std::cout << a+b << '\\n';}",
  "limits": {
    "cpu_time_limit": 2,
    "wall_time_limit": 5,
    "memory_limit": 256000
  },
  "test_cases": [
    {"id": "tc-01", "stdin": "2 3\n"},
    {"id": "tc-02", "stdin": "4 6\n"},
    {"id": "tc-03", "stdin": "0 0\n"}
  ]
}
```

Semantics:

- `mode`: `run`, `submit`, or `custom`. This helps scheduling and telemetry; it does not authorize a student or determine which cases are hidden. R2P selects the inputs server-side.
- `request_id`: required bounded opaque idempotency key, unique in the authenticated client namespace. A retried request with the same key and identical normalized payload returns the original token; same key with a changed payload returns conflict (409). Implement atomically, including concurrent retries. Do not use a student-supplied key directly as a disk path.
- `language_id`: permit only configured compatible language IDs.
- `source_code`: plain UTF-8 JSON string for a single source file. JSON encoding handles newline and quote characters; do not manually escape them twice.
- `test_cases`: nonempty, ordered array, unique bounded opaque IDs; `stdin` is a UTF-8 string, including empty string for no input. Input bytes and newlines must be preserved. If binary input is needed in the future, version the explicit base64 input support.
- `limits`: per-case overrides or defaults. Validate positive finite numbers, integer memory, server caps and relationships; reject invalid requests rather than silently lowering limits.
- Reject unknown dangerous fields (arbitrary commands, flags, mounts, callback URLs, custom network enablement).
- **Do not accept expected outputs or marks in this execution API.** These belong to the R2P grading backend.
- No ZIP is required for this request; all test inputs are separate elements in the JSON payload.

Return HTTP 202 once the evaluation has been durably accepted and scheduled, not after execution:

```json
{
  "schema_version": 1,
  "token": "opaque-generated-evaluation-token",
  "status": "queued",
  "case_count": 3
}
```

Use 400/422 for invalid input (consistent with project conventions), 401/403 for missing/invalid authorization, 409 for idempotency conflicts, 413 for oversized payloads, and 429/503 with reasonable retry guidance when admission is full/unavailable. Do not create unbounded jobs on rejected requests. Avoid queue/DB races using transactional persistence and reliable enqueue/reconciliation compatible with the existing infrastructure.

### 5.3 Multi-file request (ZIP)

Add after single-file C++/Java/Python/JS success. Same endpoint with `source_archive` instead of `source_code`:

```json
{
  "schema_version": 1,
  "request_id": "r2p-test-attempt-002",
  "mode": "submit",
  "language_id": 54,
  "source_archive": {
    "format": "zip",
    "content_base64": "<base64 ZIP bytes>"
  },
  "test_cases": [
    {"id": "tc-01", "stdin": "2 3\n"},
    {"id": "tc-02", "stdin": "4 6\n"}
  ]
}
```

Exactly one of `source_code` or `source_archive` must be present. ZIP is a transfer format for source files only; test cases remain in JSON and are never bundled into the student archive.

Use documented deterministic language conventions (e.g. main.cpp plus allowed C++ translation units; Main.java entry class; main.py; main.js) and validated manifest/entrypoint if required. Never allow an untrusted filename, entrypoint, command or manifest value to become an arbitrary host shell command. The server chooses the compile/run recipe.

Do not accept or execute uploaded `compile`, `run`, arbitrary build scripts, prebuilt executables or downloaded dependencies as part of the new API. Keep the legacy ZIP API behavior unchanged and separately governed by existing policies. See ZIP security in Section 10.

### 5.4 Poll an evaluation

```http
GET /evaluations/{token}
X-Auth-Token: <server-side R2P credential>
```

The token is a lookup identifier, not a replacement for authentication. Scope retrieval to the authenticated client namespace. Use unpredictable tokens. Unknown/unowned tokens must not disclose another client's evaluation.

Return progress for queued/running evaluations (case count and completed count). Do not expose partial raw hidden-case data to browsers. Return terminal results only to the trusted R2P service.

Example terminal response:

```json
{
  "schema_version": 1,
  "token": "opaque-generated-evaluation-token",
  "status": "completed",
  "case_count": 3,
  "completed_count": 3,
  "compilation": {
    "status": "success",
    "stdout_base64": "",
    "stderr_base64": "",
    "cpu_time_seconds": 0.42,
    "wall_time_seconds": 0.58
  },
  "results": [
    {
      "id": "tc-01",
      "status": "executed",
      "stdout_base64": "NQo=",
      "stderr_base64": "",
      "cpu_time_seconds": 0.003,
      "wall_time_seconds": 0.009,
      "memory_kb": 4096,
      "exit_code": 0,
      "exit_signal": null,
      "output_truncated": false
    },
    {
      "id": "tc-02",
      "status": "time_limit_exceeded",
      "stdout_base64": "",
      "stderr_base64": "",
      "cpu_time_seconds": 2.0,
      "wall_time_seconds": 2.1,
      "memory_kb": 4096,
      "exit_code": null,
      "exit_signal": null,
      "output_truncated": false
    },
    {
      "id": "tc-03",
      "status": "executed",
      "stdout_base64": "MAo=",
      "stderr_base64": "",
      "cpu_time_seconds": 0.003,
      "wall_time_seconds": 0.010,
      "memory_kb": 4096,
      "exit_code": 0,
      "exit_signal": null,
      "output_truncated": false
    }
  ]
}
```

Numeric values in examples are illustrative. Explicit base64 output avoids invalid UTF-8 corrupting the JSON response. The empty encoded string means zero output bytes; null indicates unavailable/not collected where applicable. Never return unreadable arbitrary binary as raw JSON or mix stdout and stderr.

### 5.5 Status semantics and grading

Evaluation lifecycle:

- `queued`: accepted, waiting.
- `running`: preparation or cases being executed.
- `completed`: all cases reached a normal contestant-caused terminal status. This includes evaluations with TLE or RE cases; it does not mean the student's solution is correct.
- `compilation_error`: compilation or supported syntax preparation failed due to student source; no cases run.
- `compilation_limit_exceeded`: compilation exceeded a known preparation resource limit; no cases run.
- `internal_error`: infrastructure or runner failure, not a contestant failure. Do not automatically award zero.
- Optional `cancelled` only if cancellation is implemented and tested.

Per-case terminal statuses:

| Status | Meaning |
|---|---|
| `executed` | Program exited successfully; R2P still must compare the output. |
| `time_limit_exceeded` | Per-case CPU or wall time limit exceeded. Expose limit kind only when reliably known. |
| `memory_limit_exceeded` | Verified memory-limit event. Do not map every killed process to MLE. |
| `runtime_error` | Nonzero exit or fatal runtime signal, not attributable to a known higher-priority resource limit. |
| `output_limit_exceeded` | Verified output cap reached. |
| `resource_limit_exceeded` | Other verified resource-limit event, optionally include a safe reason. |
| `internal_error` | Infrastructure failure; evaluation must not be treated as a fully graded attempt. |
| `not_run` | Only when preparation failed, evaluation was cancelled, or an infrastructure problem prevented execution. |

Use existing Isolate semantics for actual detection and status precedence; document mapping and test it. Never infer TLE/RE/MLE from text written by student code. If the platform cannot reliably distinguish an event, report the accurate broader status instead of fabricating a precise one.

Return IDs in original input order. At a terminal state provide a result entry for every case, including explicit `not_run` entries where applicable. Persist count and status consistently.

R2P grades:
- `executed` plus match expected output -> pass.
- `executed` plus mismatch -> Wrong Answer.
- Valid contestant-caused non-success statuses -> case fail according to question policy.
- Compile error -> compilation failure policy.
- Internal error or unexecuted infrastructure case -> retry/review; do not finalize unfair marks.
- Never let stdout JSON, markers or delimiters define a trusted execution status. They are only program output.

### 5.6 Polling and optional callbacks

Begin with asynchronous polling. R2P should use bounded polling/backoff; poll timeout is independent of execution limits and is not a student TLE. If an HTTP wait ends, the evaluation can still be running.

Do not implement arbitrary caller-controlled `callback_url` in v1. If a future callback is needed, use a preconfigured trusted destination, signed messages, bounded retries and idempotent receipt, after security review.

---

## 6. Execution lifecycle — the core implementation

Codex must implement the following using the actual existing Judge0/Isolate primitives.

### 6.1 Trusted worker

```text
Load and claim queued evaluation atomically
    |
    +-- Validate effective policy and language compatibility
    |
    +-- Initialize a dedicated compilation/preparation sandbox
    |      Stage only approved source files
    |      Compile once or perform language-specific preparation
    |      Collect trusted compiler result and bounded logs
    |      If contestant preparation error: record and stop
    |
    +-- Export validated artifact into job-private trusted storage
    |      Cleanup compile sandbox after artifact export
    |
    +-- For each test case, in original order:
    |      Acquire a safely reserved Isolate box ID
    |      Initialize clean sandbox and cgroup
    |      Stage fresh copy/read-only view of approved artifact
    |      Provide ONLY this case's stdin
    |      Start one student program with per-case limits
    |      Capture bounded output and trusted resource metadata
    |      Stop/reap all case processes and cleanup sandbox
    |      Persist case result
    |      Continue to next independent test case
    |
    +-- Mark completed only when all cases have terminal results
    |
    +-- Ensure cleanup/release on success, failure or interruption
```

The loop is in the trusted worker (outside the sandbox). Do not put an N-case loop in student driver code or a shared untrusted run script.

Conceptual pseudocode, not a drop-in implementation:

```ruby
def perform(evaluation_id)
  evaluation = claim_evaluation!(evaluation_id)
  artifact = nil

  begin
    preparation = prepare_in_isolated_box(evaluation)
    record_preparation!(evaluation, preparation)

    unless preparation.success?
      finalize_preparation_failure!(evaluation, preparation)
      return
    end

    artifact = preparation.protected_artifact

    evaluation.cases_in_order.each do |test_case|
      result = with_clean_execution_box do |box|
        stage_artifact!(box, artifact)
        result_from_isolate(
          box: box,
          stdin: test_case.stdin,
          recipe: artifact.trusted_runtime_recipe,
          limits: evaluation.effective_case_limits
        )
      end
      persist_case_result!(evaluation, test_case, result)
      # A contestant TLE/RE/MLE/WA-equivalent output does not stop this loop.
      # An infrastructure failure must follow the documented retry/failure policy.
    end

    finalize_completed_if_all_cases_finished!(evaluation)
  ensure
    cleanup_all_owned_resources!(evaluation, artifact)
  end
end
```

Use actual Ruby classes and error handling for claim, retry, finalization and cleanup. Ensure cleanup exceptions do not silently overwrite successful results or leave a job marked complete when isolation failed.

### 6.2 Compilation sandbox

- The compiler itself handles untrusted source. Run compilation under an isolated sandbox, not directly on the host.
- Use separate compilation CPU, wall, memory, output, process, artifact-size and disk bounds. Do not give the compiler a per-case execution timeout by accident.
- Compile once per evaluation attempt using a deterministic, server-owned recipe.
- For Python/JavaScript use one bounded syntax/preparation stage according to the selected runtime; do not falsely claim native compilation.
- No hidden inputs or expected outputs are available in the compile sandbox.
- On preparation failure record an accurate status, bounded logs and mark all cases not run.
- Do not reuse the compile sandbox as an uncleared runtime sandbox.

### 6.3 Artifact staging

- Store artifact bundles outside every student-visible directory, in a private worker-owned job/attempt directory with restrictive permissions.
- The artifact is still untrusted executable/data. Never run, load, deserialize as executable Ruby/host objects, or invoke it outside Isolate.
- Export only approved regular files needed at runtime (binary, class files, or controlled source modules and runtime files). Reject or safely handle anything unexpected; do not copy the entire untrusted worktree with symlink following.
- Validate file type, paths and sizes, prevent path traversal, symlink/hardlink escape and special files, and enforce total bundle limits.
- Keep the protected original immutable from executions. Each case receives its own fresh copy or a verified read-only mapping where supported. No shared writable artifacts.
- Avoid expensive duplicate staging where safe, use bounded copy strategies/reflinks/read-only mounts only after verifying actual isolation and measuring improvement.
- Do not store artifact blobs in public HTTP endpoints, the student browser, or cross-evaluation caches.
- Delete artifacts on terminal completion/cancellation/failure, subject to safe bounded cleanup/recovery. An attempt retry may recompile; compile-once is per attempt, not an exactly-once guarantee under crashes.

### 6.4 Independent case sandbox

- Each case gets fresh filesystem/process state, clean cgroup/resources and fresh runtime startup. A sequential worker may reuse a reserved Isolate box ID only after verified termination, cleanup and reinitialization.
- Box IDs must be allocated without collision across legacy and new workers/processes/replicas on the same Isolate host. Audit the existing scheme and reserve/lease disjoint IDs or integrate with the same allocator; avoid deriving IDs from arbitrary student input. Release only after clean teardown. Quarantine dirty/uncertain boxes.
- Only this case's stdin is available; no other hidden inputs or test answers are staged.
- Use server-owned runtime commands/args with safe process invocation (argument arrays, fixed paths, no interpolation of user data into privileged shell commands).
- Constrain total CPU and memory usage across descendant processes using supported cgroups and verified options, rather than individual-process limits that create loopholes.
- Allow only required runtime files; no deploy secrets, worker config, DB/Redis credentials, host mounts, other jobs, Docker socket, host metadata or unrestricted proc/network access.
- Disable network access. Ensure the actual sandbox does not inherit network access through configuration or mounts.
- Use trustworthy external status metadata, not student-controlled files, for exit status, times and resource-violation results.
- Capture stdout/stderr externally through trusted sinks, ideally inherited controlled file descriptors or the validated upstream capture mechanism. Protect worker metadata storage; do not treat paths that can be replaced by untrusted code as trusted records.
- Enforce output/disk/process limits, stop descendants and cleanup even if student code crashes, loops, exits early or launches permitted threads/processes.
- Clean temporary files, release cgroups/box resources, and verify the next case cannot see prior writable state.
- Persist results with a unique evaluation/case key and attempt provenance; never double-count cases after retries.

### 6.5 Auto Main Generator compatibility

R2P will generate one driver per function signature/language and combine it with student code before calling this API. The driver handles just **one case**, not the entire test suite.

Example:

```cpp
#include <iostream>
class Solution {
public:
    int add(int a, int b) { return a + b; }
};
int main() {
    int a, b;
    std::cin >> a >> b;
    Solution solution;
    std::cout << solution.add(a, b) << '\n';
}
```

For three inputs, the worker compiles this once and runs it in three independent sandboxes. The main function is started three times, each time with different stdin, and global/static variables are freshly initialized. Student helper functions compile normally; the driver calls the designated function only.

Do not auto-generate a second main in Judge0. Treat function-based combined source like any ordinary STDIN/STDOUT program. The future R2P driver generator will own type schemas, parsing, serialization and reserved identifiers; its outputs can use a defined format which R2P validates independently.

---

## 7. Language adapters

Implement and test all four with the actual installed toolchains and library versions. Do not rely on language-ID guesses, host compiler availability or downloads.

| Language | Preparation | Artifact | Fresh per-case execution |
|---|---|---|---|
| C++ | Compile/link once using an approved compiler recipe | Native executable | Execute program directly in Isolate |
| Java | Compile once using approved JDK recipe | Validated class-file tree (or approved controlled bundle) | Start JVM with fixed classpath/entry class and appropriate resource flags |
| Python 3 | One bounded syntax check/prepare (no user module import on host) | Validated source/module bundle | Start sandboxed interpreter |
| JavaScript | One bounded syntax check/prepare (no executing user code for preparation on host) | Validated source/module bundle | Start sandboxed Node.js |

Preparation commands should reuse existing language definitions where safe. Actual runtime commands (flags, libraries, versions, entrypoint conventions) must be recorded and regression-tested.

Important details:

- A compiled C++ artifact is reused across cases; never rerun the compiler during a case.
- Java requires enough memory and thread/process capacity for the JVM. Synchronize runtime heap limits with sandbox memory limits; heap size is not total JVM memory.
- Python and JavaScript do not receive the same compilation savings as C++/Java. Their repeated interpreter/runtime startup remains part of the workload.
- Python/JS single-file and approved local module imports must work; do not install packages per evaluation.
- For multi-file C++, compile the validated translation units once; for Java compile the intended approved source set and run an agreed entry class. Do not evaluate arbitrary build manifests in privileged context.
- If a requested runtime is not supported by installed versions, reject it clearly rather than falling back to another language.
- Runtime output comparison is independent of language; R2P defines exact or problem-specific comparison rules.

Initial technical milestone: C++ single-file compile-once proof with an integration test that counts exactly one compile event and exactly N runtime execution events. Then add adapters one by one with equivalent tests.

---

## 8. Resource limits and fairness

### 8.1 Terminology

- CPU time: CPU processing time spent by the sandboxed program (and descendants under aggregate accounting).
- Wall time: elapsed time from a case's execution start to end, including CPU scheduling waits/sleep. Queue wait and compilation are measured separately.
- CPU extra time: Isolate/Judge0 grace/measurement allowance; do not grant additional accepted normal execution beyond the configured CPU threshold.
- Memory limit: memory budget enforced by the compatible sandbox/cgroup configuration.
- Stack limit, max file size, process/thread limit: additional independent resource safeguards.
- Output cap: maximum bytes captured for stdout and stderr, separate from a memory limit.
- Worker concurrency: simultaneous evaluations/resources in flight, not number of connected students.

### 8.2 Three layers

1. R2P administrator/question policy chooses requested per-case values within server caps.
2. R2P-Judge0 config enforces allowed minimums, maximums, defaults, language-specific policies and queue/payload limits. Do not let clients bypass them.
3. Execution controller applies them to every independent compiler/runner invocation.

The existing `judge0.conf` uses settings such as `CPU_TIME_LIMIT`, `MAX_CPU_TIME_LIMIT`, `WALL_TIME_LIMIT`, `MAX_WALL_TIME_LIMIT`, `MEMORY_LIMIT` and related options, with version-specific semantics. Verify actual defaults before modifying anything; add namespaced settings for the new feature where needed so the legacy endpoints are unaffected.

### 8.3 Illustrative development defaults (not production decisions)

| Runtime | Per-case CPU (s) | Per-case wall (s) | Memory starting point |
|---|---:|---:|---:|
| C++ | 2 | 5 | 256000 KB |
| Java | 3 | 8 | 512000 KB |
| Python 3 | 4 | 8 | 256000 KB |
| JavaScript | 3 | 8 | 512000 KB |

These values are candidate starting points, not measured defaults. Verify toolchain startup and effective memory accounting. Make limits configurable and require server maxima to be compatible. For local development, suggested compile CPU 15s, compile wall 30s and compile memory cap 512000 KB or higher only when necessary for the supported compiler; evaluate actual JVM/compiler requirements.

Other starting policy candidates:

- CPU extra time: 0.5s, if compatible with installed Isolate.
- Number of runs: 1 per case, not N benchmark repetitions.
- Network: always disabled.
- Output capture: 64 KiB per stream per case as an initial configurable cap; reject/mark output-limit failures according to measured behavior and document actual units.
- Process/threads: bounded language-specific values, tested with runtimes; no one-size-fits-all limit.
- Maximum case count: 50 for initial local development, configurable; no unlimited cases.
- Maximum source: 256 KiB default single-file; zip 1 MiB compressed, 8 MiB expanded, at most 100 files for initial local development. Cap individual entries too.
- Total stdin per evaluation: 2 MiB initial; per-case max 256 KiB. Enforce total response/output/disk limits as well; size the total cap to support all accepted cases' guaranteed capture budgets or reject upfront.
- Queue depth, global worker pool and concurrent boxes: measured, configurable; use conservative concurrency first.
- Do not automatically increase production maximums or open network access to make tests pass.

Choose final values after benchmarking representative exam questions and host CPU/RAM/disk constraints. If a caller exceeds caps, return a validation error rather than silently changing the assessment.

### 8.4 Why we do not use one global 10-second CPU limit for 20 cases

Every case gets its own CPU/wall/memory restrictions, reset for the next case. For a 2s CPU limit, a 20-case job can theoretically consume about 40 CPU seconds of student computation, plus bounded extra time/overhead and compilation. It may actually finish in milliseconds or a few seconds.

There must still be a bounded maximum job size and worker watchdog. Compute a conservative job deadline from compile wall budget, sum of per-case wall budgets, and bounded sandbox setup/teardown/retry overhead. Reject jobs whose worst-case budgets exceed configured admission policy before acceptance. A shorter global deadline which stops a valid case must not be represented as a student's TLE or zero marks. If a watchdog or host issue cuts a job short, mark infrastructure failure and follow retry/review.

Measure queue time, compiler time and case execution time separately. No arbitrary queue timeout should be counted against a student.

### 8.5 Scheduling and load control

- One queued evaluation per accepted Run/Submit request; do not launch 20 unbounded parallel sandboxes.
- Sequential cases per evaluation by default. Enable case-level parallelism only after a benchmark with a strict global reservation of box/CPU/memory capacity; do not assume more concurrency means lower latency.
- Configure worker count from actual CPU/RAM/peak compile/run memory, not a guessed fixed number of student connections.
- Backpressure per client/service, max queue depth and bounded job admission. Use idempotency for accidental retries.
- If separating Submit and Run priorities, ensure bounded fairness for both, and prevent an attacker from starving other users by labeling all traffic Submit. R2P is the trusted caller and handles per-student rate limiting, active Run limits and abuse controls.
- If long evaluation jobs monopolize workers, measure fairness and consider bounded scheduling changes later; avoid unsafe artifact-sharing between hosts.
- Retries for transient infrastructure errors must be bounded and rate-limited. Resume only if provenance and isolation are reliable; otherwise recompile once in a new attempt and re-evaluate consistently. Do not retry contestant errors automatically.
- No fail-fast on wrong answer or TLE for the default evaluation policy: all cases must be graded independently.

---

## 9. Durable state, error handling and cleanup

Use actual Rails database and job infrastructure. Add migrations for new entities, not destructive changes to existing submissions.

Suggested evaluation fields: generated token, client scope, request ID, canonical request fingerprint, schema/version, language, mode, requested/effective limits, status, preparation result, case count, completed count, timestamps, attempt number, controlled error reason.

Suggested case fields: evaluation FK, opaque case ID, order, input, status, bounded stdout/stderr, metrics, exit metadata and attempt provenance. Use unique constraints for scope/request ID and evaluation/case identity. Index token, status and relevant queue/cleanup attributes. Avoid secrets and unnecessary PII. Store source/input in private storage with limited retention.

Lifecycle requirements:

- Atomically claim each evaluation attempt. A duplicate worker job cannot start two live executions for the same attempt.
- Define valid state transitions. Do not mark completed until all cases have contestant terminal results and cleanup is known safe.
- Persist case results atomically; recover from process interruptions. Idempotent retries must not generate duplicate terminal results.
- Use `ensure` and time-bounded cleanup for all boxes and artifacts; record failures.
- Restart/recovery procedure: detect expired worker leases and orphaned resources, safely reap only resources proven owned by the dead attempt, and reconcile durable state. Do not delete active or legacy Judge0 resources.
- Distinguish transient infrastructure errors (DB unavailable, Isolate init/cleanup failure, disk full, host OOM, missing runtime, worker death) from student failures.
- Use sanitized public error codes and bounded debug details authorized for operators. Do not return host paths or secret configuration.
- Use a documented configurable retention policy for raw code, input, output, logs and evaluation metadata. Example test retention: 24 hours; production retention requires R2P operational policy. Expired data cannot be recovered through the API unless explicitly retained. Keep idempotency tombstones/fingerprints for the documented retry window as appropriate.
- Securely clear temporary artifacts; do not claim physical media erasure guarantees.
- Ensure shutdown/restart behavior and queue recovery are tested.

---

## 10. Security requirements — mandatory for exam usage

Treat all code, archives, inputs and program output as untrusted, including malicious submissions. This is a high-stakes grading service.

### Trust boundaries

```text
R2P server (trusted grader, expected answers)
       |
Authenticated private API
       |
Judge0 worker (trusted orchestration, external metadata)
       |
+------+-----------------------------+
|  Compile sandbox (untrusted code) |
+------------------------------------+
       |
Protected untrusted artifact (data, not host execution)
       |
+----------------+  +----------------+  +----------------+
| Case 1 sandbox |  | Case 2 sandbox |  | Case N sandbox |
| ONLY stdin 1   |  | ONLY stdin 2   |  | ONLY stdin N   |
+----------------+  +----------------+  +----------------+
```

Enforce:

- Keep the API/worker and grading metadata outside student sandboxes. Reuse vetted Isolate primitives and supported container/cgroup configuration.
- Never store all test cases, expected outputs or a trusted grading script in a student-writable workspace.
- A program may naturally read/echo the current case's input; this is unavoidable. R2P must not forward hidden-case stdout/stderr, inputs or detailed errors to the student browser. Restrict hidden results to safe summaries.
- Expected outputs remain R2P-side for secure comparison. A student program's stdout is an answer, not a trusted verdict, even if it prints a status marker.
- No cross-case mutable filesystem, process, environment or resource state; no student-writable shared artifact.
- Trust only sandbox-produced external metadata and server-created result boundaries. Do not parse a student-provided marker as a status.
- Keep network disabled for both compile and execute, unless a separately reviewed future engine requires it. Do not mount secrets, host services or excessive writable paths.
- Validate all numeric, size, ID, filename and enum fields before use. Never substitute arbitrary user data into shell commands or privileged paths.
- Service-to-service authentication, client scoping, TLS/private network in production, no direct frontend API access. Restrict incoming access appropriately. Do not expose secrets through logs or returned errors.
- Do not increase privileged container access beyond the supported, audited isolation model. If required host/cgroup features are unavailable, fail startup or disable the new feature rather than falling back to unsafe execution.
- Keep standard Judge0 endpoints and their security behavior unchanged; separately document any upstream hardening recommendations.
- Counters and audit events should contain IDs/counts/reasons, not student source, hidden input, or raw output by default.

### ZIP validation

- Strict base64 decode; reject corrupt or unsupported archives.
- Enforce compressed size, entry count, maximum total expanded bytes while streaming, per-entry size, depth, allowed paths/extensions and safe compression behavior. Do not trust archive header sizes alone.
- Reject absolute paths, parent traversal, path collisions, duplicate entries, ambiguous separators, symlinks, hardlinks, device/special files, incompatible/encrypted archives, executable upload formats and reserved runner filenames.
- Extract into private isolated staging with safe path resolution, not a privileged shared work directory. Verify no extraction path escapes the destination. Safely handle failures and cleanup.
- Never run an uploaded script as the trusted execution controller. Never extract an archive of expected test outputs into student environment.
- Do not implement arbitrary network dependency fetching or package-install hooks.

### Security verification

Test controlled benign fixtures on the isolated development instance: inability to access another case's files; no carryover of writable data or background descendants; output resembling JSON/status markers does not change the trusted verdict; network blocked; metadata and artifact directory inaccessible; invalid archives rejected; oversized inputs/output bounded; concurrent evaluations do not mix IDs or results. Test normal language features such as Java worker threads within the configured policy.

These checks are necessary, not proof of absolute security. Require code review and appropriate security review before real university assessments.

---

## 11. Performance, metrics and observability

Track these independently:

- Evaluation queue wait, preparation duration, total evaluation duration.
- Count of compilation/preparation invocations per evaluation attempt (target exactly one for a successful attempt).
- Number of started/completed case sandboxes and cleanup failures.
- Sandbox init/stage/run/cleanup wall time; actual per-case CPU and peak memory as available.
- Artifact size, copy overhead, stdout/stderr truncation.
- Active workers/boxes, available box capacity, queue depth, admission rejection, job retries, internal errors, status categories.
- Throughput in submissions/evaluations per second; p50/p95/p99 response or completion latency; CPU-seconds per completed evaluation; CPU utilization, RAM peaks and disk usage.
- Distinguish student errors from infrastructure errors.

Use structured logs with evaluation token or safe correlation IDs and case IDs. Avoid source/hidden inputs/raw output in logs. Reuse available health/metrics infrastructure and add minimal required metrics; no unnecessary third-party services.

### Expected vs measured

Illustrative CPU-cost example for 20 C++ test cases:

| Operation | Recompile per case | Compile once with isolation |
|---|---:|---:|
| Compilation CPU (assume 500 ms each) | 10,000 ms | 500 ms |
| Case sandbox setup/cleanup (assume 10 ms each) | 200 ms | 200 ms |
| Student execution (assume 20 ms each) | 400 ms | 400 ms |
| Simplified total | 10,600 ms | 1,100 ms |

This deliberately omits compilation sandbox setup, artifact copying, DB/queue work and other overhead. It is an illustrative calculation, not an actual prediction or benchmark.

### Benchmark methodology

1. On an isolated test environment, establish baseline with standard Judge0 individual submissions (or stock batch API with equivalent jobs).
2. Compare the same code, language version, limits, test inputs, output policy, hardware and worker capacity against the custom API.
3. Use synthetic representative fixtures: trivial and nontrivial C++/Java, Python/JS, different input sizes, timeout-heavy cases, compile errors, output-heavy programs, ZIP programs.
4. Measure 1, 5, 20 and 50 cases (within configured policy); test a higher count only after deliberate capacity changes and validation.
5. Start concurrency at 1, then increment gradually (e.g. 4, 8, 16, 32, 64), bounded by capacity and queue limits. Simulate Run and Submit mix, including bursts and slow submissions. Stop when safety limits or service health degrade; never run against production.
6. Report worker count, CPU/RAM/kernel/image/Isolate versions, actual configuration, number of repeated samples, p50/p95/p99 latency, throughput, CPU/RAM/disk cost, rejected requests, timeouts and correctness.
7. Compare expected output equivalence for deterministic valid programs and independent case statuses. Measure separately by language, not only C++.
8. Verify all malformed/adversarial test cases leave no resource leaks and do not cause unfair grading.
9. Document conclusions and any bottleneck: compilation, startup, sandbox staging, queues, DB or interpreter startup.
10. Decide production worker counts and limits only after measured results. There is no guaranteed universal percentage speedup or response time.

---

## 12. Test plan and acceptance criteria

At minimum, add automated tests using the existing project's test framework. Unit tests validate contracts and policy logic; real integration tests must exercise actual Isolate on supported Linux. Use synthetic questions and no student exam data.

| ID | Test | Expected result |
|---|---|---|
| T01 | C++ source, 5 valid inputs | One compile, five fresh runs, correct distinct outputs. |
| T02 | C++ valid inputs include wrong result | Worker returns output; R2P-side example grader reports correct partial marks. |
| T03 | Input-dependent infinite loop at case 5 of 20 | Only that case gets TLE; cases 6–20 still execute. |
| T04 | Sleeping/blocking case | Wall limit triggers; next case runs. |
| T05 | Runtime crash at an intermediate case | Correct status; later cases unaffected. |
| T06 | Verified memory limit violation at one case | Correct typed status if supported; later cases unaffected. |
| T07 | Excessive stdout/stderr | Output cap enforced; bounded response; later cases run. |
| T08 | Invalid C++ source / Java compile error | Preparation failure, no case run; bounded diagnostic. |
| T09 | Compiler resource limit | Preparation limit failure and secure cleanup. |
| T10 | Single-file Java, Python, JS | Correct output, one preparation, independent case runs. |
| T11 | Static/global variables | Case starts fresh; no prior program state. |
| T12 | Temporary file created in first case | Subsequent case cannot observe first case's file. |
| T13 | Permitted child process/threads during a case | Resource limits and teardown account for descendants; no survivors. |
| T14 | Hidden inputs isolation | Each case sees only its own input; other case data/answers unavailable. |
| T15 | Output containing fake result/status markers | Treated as raw output; trusted verdict unaffected. |
| T16 | Network access attempt in controlled fixture | Denied under configured policy. |
| T17 | Empty/multiline/Unicode stdin; trailing newline | Bytes preserved; deterministic output encoding. |
| T18 | Non-UTF-8 output | Safe base64, JSON remains valid. |
| T19 | Invalid/duplicate case ID, unsupported language, invalid limits | Clear validation error; no job created. |
| T20 | Same request ID and identical payload retried concurrently | One accepted evaluation, same token. |
| T21 | Same request ID with changed payload | HTTP 409. |
| T22 | Missing credential / unauthorized token lookup | Rejected without disclosing evaluation details. |
| T23 | Admission queue full | Backpressure without orphaned jobs. |
| T24 | Worker interruption / service restart | Bounded safe recovery; no duplicate results or leaked resources. |
| T25 | Isolation init/export/staging failure | Infrastructure error, not wrong answer; cleanup. |
| T26 | Concurrent new and legacy jobs | No box-ID collision, cross-job data or regressions. |
| T27 | Valid multi-file ZIP in each supported language | One preparation; correct independent outputs. |
| T28 | Invalid/oversized ZIP or unsafe archive paths | Rejected without writing outside allowed staging. |
| T29 | Long valid suite where combined CPU > one-case limit | All cases finish provided each stays within own limits. |
| T30 | Auto-generated one-case driver passed as source | Correct N isolated function executions, no extra driver generation. |
| T31 | Entire evaluation completion after mixed PASS-like/TLE/RE cases | All IDs ordered; compilation counted once; outputs and statuses consistent. |
| T32 | Cleanup on success, failure and retries | No stale artifact, sandbox/cgroup residue or child processes. |
| T33 | Existing Judge0 endpoints, single and batch submissions | Existing behavior and tests remain valid. |
| T34 | Excess total payload/job budget | Rejected before execution; no unfair global TLE. |
| T35 | Load/overload test | Bounded queues and resource use; no cross-evaluation failures; measured, documented performance. |

Use compile-invocation instrumentation or controlled wrapper counters, not merely an assumption based on response time, to prove compile-once semantics. If a limit event is indistinguishable in a particular Isolate version, test the truthful mapped status and document that limitation.

Example acceptance test case input:
- Student code processes any integer except a designated valid fixture value, where it contains an input-dependent loop.
- Submit inputs leading to normal results, then that value, then normal inputs.
- Assert one preparation, a specific case TLE, later case output correct, independent measurements and empty sandbox/resource ownership after teardown.

Actual grading example: a 20-case question with equal case weights and 15 passing cases yields 75% under that specific R2P policy. Judge0 returns execution evidence; it does not assign 75%.

---

## 13. Implementation phases (execute in order)

### Phase 0 — repository audit and baseline
- [ ] Identify actual Judge0 version/commit and architecture.
- [ ] Read repo instructions, license, security notes and test procedures.
- [ ] Create feature branch and local development environment; record commands.
- [ ] Run existing tests and a simple standard submission in isolated test instance.
- [ ] Capture baseline current behavior and a small timing sample.
- [ ] Identify reusable Isolate functions, box ID allocation and cleanup constraints.
- [ ] Record actual limits and supported toolchains; confirm cgroups/namespaces work.

Gate: no unsafe fallback. If the local environment cannot support real isolation, document and set up a compatible test VM; do not silently fake integration tests.

### Phase 1 — C++ compile-once proof of concept
- [ ] Implement trusted sandbox service and safe box allocation/release.
- [ ] Compile in a dedicated sandbox once.
- [ ] Safely export private artifact; cleanup compile box.
- [ ] Run N inputs in fresh execution sandboxes with per-case limits.
- [ ] Capture outputs/metadata and continue after TLE/RE.
- [ ] Demonstrate one compile and N executes with instrumentation.
- [ ] Test fresh state, cleanup and basic comparison to baseline.

Gate: demonstrate real compile-once and isolation before layering features.

### Phase 2 — durable API and queue
- [ ] Add evaluation/case models, migrations, controlled state transitions.
- [ ] Add authenticated POST/GET/capabilities routes.
- [ ] Validate requests, limits, payload sizes and language selection.
- [ ] Implement atomic idempotency and durable enqueue/claim/recovery.
- [ ] Integrate worker-side evaluation orchestration.
- [ ] Return ordered typed results, resource metrics and base64 output.
- [ ] Add backpressure and bounded retries.

Gate: documented API works end-to-end with C++ and legacy API still works.

### Phase 3 — language adapters
- [ ] Java compile/class artifacts and JVM runtime limits.
- [ ] Python 3 preparation/source artifacts and interpreter.
- [ ] JavaScript Node.js preparation/source artifacts and runtime.
- [ ] Validate toolchain versions, syntax errors, helper functions, arrays, empty/multiline input and state isolation per language.
- [ ] Test combined one-case drivers as ordinary programs.

### Phase 4 — multi-file ZIP
- [ ] Strict validation and isolated extraction.
- [ ] Approved source layout and server-generated build/run recipes.
- [ ] One preparation and independent execution per case across supported multi-file layouts.
- [ ] Archive and file-size security tests; no untrusted scripts used as controllers.

### Phase 5 — production readiness work (development environment)
- [ ] Complete remaining resource enforcement, status mapping and cleanup/recovery.
- [ ] Add structured logs, metrics, health checks, configuration docs.
- [ ] Run automated unit + real Isolate integration + legacy regression tests.
- [ ] Perform security review and load benchmarking under representative workload.
- [ ] Document discovered limitations and correct unsafe findings.
- [ ] Prepare reproducible versioned images and rollback instructions.
- [ ] Deliver final completion checklist and API contract for R2P integration.

Do not deploy to production as part of these phases. If a phase cannot be completed safely or an acceptance test fails, state it clearly and fix or document the release blocker.

---

## 14. Local development and operational handoff

After the user forks/clones Judge0, work from the fork root.

Illustrative non-destructive Git setup (adjust to verified repo URL; do not rerun if already configured):

```bash
cd ~/Projects/R2P-Judge0
git status
git remote -v
git rev-parse HEAD
git switch -c feature/r2p-multi-sandbox-evaluation
```

Confirm upstream remote before adding it. Use the repository's actual supported build/Compose commands. Do not invent commands for a version you have not inspected.

Optional read-only checks for the operator's existing Judge0 installation (run by owner if needed, not automatically by Codex against production):

```bash
curl -s http://localhost:2358/version
curl -s http://localhost:2358/config_info
nproc
lscpu
free -h
docker ps
docker stats --no-stream
```

Use authenticated access where configured. Do not paste secrets, complete production configuration or candidate data into files/logs.

Provide `docs/r2p/LOCAL_SETUP.md` with tested commands for:
- Required OS/kernel/Isolate/cgroup compatibility.
- Build versioned custom API and worker images.
- Configure development credentials and namespaced feature settings via a sample config (no real secrets).
- Start isolated Compose project with its own DB/Redis and localhost API binding.
- Apply required migrations using actual project commands.
- Check health/capabilities and make sample authenticated create/poll requests.
- Run automated tests and benchmark.
- Stop/remove only the development project and its explicitly authorized artifacts; do not remove production volumes.
- Troubleshoot known prerequisites without disabling security.
- Production migration/backup/rollback steps for later operator approval.

Plan a feature flag/configuration to disable the new evaluation routes/worker processing safely. Existing deployments should continue functioning when new feature is disabled. Document queue drain behavior before disabling or upgrading.

### Eventual deployment strategy (not authorized now)

1. Deploy the custom service in a separately secured staging environment.
2. Test old and new APIs and end-to-end R2P client there.
3. Use a versioned image tag and pin dependencies; review upstream security changes.
4. Backup production state according to policy before migration; ensure database compatibility.
5. Approve release only after functional, security and load testing.
6. Switch R2P using a feature flag and service URL/client contract, not merely a port change. Retain old engine and client path for rollback.
7. Drain in-flight evaluations on rollback or mark/retry safely; do not lose or double-grade submissions.
8. Retire old instance only after stability and explicit operator approval.

---

## 15. R2P integration contract for the next development phase

Once this repository is ready, the separate R2P repository implements:

1. Existing Standard I/O question type, unchanged.
2. New Function-Based question type with metadata: function name, ordered parameter names/types, return type, question constraints and visible/hidden typed inputs.
3. Starter code generator and one-case driver generator per language. Generate supported signatures automatically; complex/interactive problems may require separately designed templates.
4. Server-side test-case selection:
   - **Run Code:** visible test cases only.
   - **Submit Code:** all required cases, including hidden.
   - **Custom Input:** exactly the custom case.
5. Build final single-case source (or approved multi-file ZIP) and send one custom evaluation request with selected cases and resource policy. Include a server-created idempotency key.
6. Poll the new API and preserve pending/completed state correctly.
7. Decode base64 output safely. Compare with expected values using versioned question-specific comparison rules (exact text, normalized whitespace, structured values, float tolerance or other approved comparators as appropriate).
8. Compute partial marks accurately and persist results idempotently; do not mark the entire evaluation failed merely because one case returns TLE/RE.
9. Keep hidden inputs, expected outputs and raw hidden stdout/stderr server-side; the student's browser receives only allowed safe feedback.
10. Use server-side auth to Judge0; never place its token in public frontend environment variables or call it directly from browser.
11. Prevent duplicate active Runs, apply measured rate controls, prioritize Submit fairly, use async handling and bounded retry/polling.
12. Keep existing Judge0 client behind feature flag for rollback; migrate question formats only when explicitly required.

Example R2P engine behavior:

| Action (3 visible + 17 hidden) | API requests | Prepared/compiled | Fresh case executions |
|---|---:|---:|---:|
| Run | 1 | 1 | 3 |
| Submit | 1 | 1 | 20 |
| Custom | 1 | 1 | 1 |

The new API does not need to know student identity, question title, exam name, correct outputs or marks except an opaque request identifier for correlation. Use only necessary input data.

Do not implement these R2P-facing application features in this Judge0 fork.

---

## 16. Decisions that must be recorded, not guessed

The owner has selected the architecture but has not supplied the live Judge0 version, actual server hardware, worker count, production resource limits, exact toolchain versions or production deployment topology.

Record:

- Actual fork/tag/commit and supported Judge0/Isolate version.
- Compatibility of current sandbox system and host/cgroup mode.
- How artifacts are transferred safely and how box IDs are reserved.
- Actual language IDs/compiler versions and multi-file conventions.
- Exact new settings, effective caps, retention and limits.
- Authentication mechanism and API error/status mapping.
- How memory and timeout events are detected in this version.
- Benchmark data, supported throughput and identified bottlenecks.
- Any changes to proposed file structure or contract, with reasons.
- Unresolved constraints, unverified tests and release blockers.

No automatic alternative such as shared test-case ZIP or single-process loop may be substituted if independent sandbox execution fails. Discuss such architectural changes with the owner.

---

## 17. Definition of done / Codex final report

- [ ] Code implemented, migrations and config examples included.
- [ ] Existing Judge0 APIs and behavior preserved and regression tested.
- [ ] New authenticated asynchronous evaluation API documented and usable.
- [ ] Compiled languages compile once per evaluation attempt; interpreted languages prepare once as documented.
- [ ] Every test case executes in a genuinely fresh isolated environment with independently enforced limits.
- [ ] A failing/looping/crashing case does not prevent later cases from being evaluated.
- [ ] Trusted per-case IDs, statuses, outputs and measurements are returned; no grading trust in stdout.
- [ ] Source/artifact/test input isolation and ZIP validation verified.
- [ ] Four supported languages and approved multi-file layouts tested.
- [ ] Queue/backpressure, idempotency, retries, cleanup and restart recovery tested.
- [ ] Resource limits and overflow behavior validated without unaudited privilege changes.
- [ ] Unit, integration, legacy regression and security tests run; commands and results saved.
- [ ] Baseline and new performance measured on same environment; no fake claims.
- [ ] Local development deployment/build instructions reproducible; production untouched.
- [ ] R2P API integration guide complete.
- [ ] Remaining limitations and any security/performance blockers explicitly listed.

At completion provide:
1. Summary of implemented features and changed files.
2. Actual architecture and relevant deviations from this plan.
3. Exact tested API request/poll examples and sample response.
4. Test commands, pass/fail counts, limits of validation, and environment used.
5. Benchmark comparison and recommended configuration based on measured evidence.
6. Local run, stop, and upgrade notes plus safe production rollout/rollback proposal.
7. Commit/branch status and unresolved work.

**The final goal is a reliable, measurable compile-once multi-sandbox evaluation feature in R2P-Judge0 — not merely fewer HTTP requests and not a shared-sandbox optimization.**
