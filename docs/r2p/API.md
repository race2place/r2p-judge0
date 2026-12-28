# Evaluation API v1

Set `R2P_ENABLED=true` and configure `R2P_CLIENTS` as space-separated
`client=secret` pairs. Use a unique random secret of 32 to 256 bytes per
service. Multiple keys for one client allow rotation. Send only the
`X-R2P-Token` header from a trusted backend. Any configured legacy
authentication still applies. Use a private TLS endpoint outside local tests.

Run the development service as described in [local setup](LOCAL_SETUP.md).
The local token lives in `tmp/r2p-vm/dev-token`. The HTTP smoke test uses
a ZIP fixture and exercises a duplicate retry and polling.

```bash
python3 scripts/dev/r2p-http-check
```

The following example uses a regular one-case program. Set a fresh request
ID for each new action. Reuse the same ID and normalized payload when
retrying the same action.

```bash
base=http://127.0.0.1:2359/evaluations
header="X-R2P-Token: $(cat tmp/r2p-vm/dev-token)"
curl -fsS -H "$header" "$base/capabilities"
curl -fsS -H "$header" -H 'Content-Type: application/json' "$base" -d '{
  "schema_version":1,"request_id":"example-001","mode":"submit","language_id":54,
  "source_code":"#include <iostream>\nint main(){ int x; std::cin >> x; std::cout << x * 2; }",
  "test_cases":[{"id":"tc-0","stdin":"0"},{"id":"tc-1","stdin":"1"},
    {"id":"tc-2","stdin":"2"},{"id":"tc-3","stdin":"3"},{"id":"tc-4","stdin":"4"}]
}'
curl -fsS -H "$header" "$base/$token"
```

POST returns 202 with schema_version, token, current status and case_count.
The same client and request ID with a different payload returns 409.
A missing or invalid header returns 401. Unknown or foreign tokens return
404. Invalid requests return 422, oversized payloads 413, unsupported media
415 and full admission 429 with Retry-After. Disabled routes return 404.

Poll with bounded exponential backoff. Queued and running responses contain
counts only. Terminal responses contain ordered results, including not_run
entries. The tested five-case response is recorded in [the sample](sample-response.json).
A poll timeout leaves the evaluation pending. Decode stdout_base64 and
stderr_base64 separately. CPU and wall measurements are seconds and peak
memory is in KiB. Compare only executed output with the expected value
using the question's versioned comparator. R2P owns marking, hidden data
and partial credit. For equal case weights, 15 passing cases out of 20
earn 75%. Internal errors require review or a separate retry with a new key.

Mode accepts run, submit or custom. Select visible, all or custom inputs
on the backend. Supply the generated one-case driver as ordinary source.
Keep expected answers, marks, credentials and hidden outputs server-side.

| ID | Runtime | Entry | Default CPU / wall / memory |
| --- | --- | --- | --- |
| 54 | GCC 9.2.0 | main.cpp | 2s / 5s / 256000 KiB |
| 62 | OpenJDK 13.0.1 | Main.java | 5s / 10s / 512000 KiB |
| 63 | Node 12.14.0 | main.js | 5s / 10s / 512000 KiB |
| 71 | Python 3.8.1 | main.py | 4s / 8s / 256000 KiB |

Use exactly one of source_code or source_archive. The latter is an object
with format set to zip and content_base64 containing strict base64. Use a
flat source-only ZIP with ASCII identifiers, no extra fields or comments,
stored or deflated files and matching local and central headers. C++ accepts
.cpp, .h and .hpp. Java uses default-package .java files. Python uses .py
and Node uses CommonJS .js. Uploaded build scripts and binary artifacts are
rejected. Use the capabilities endpoint to discover effective limits.

Maximum request 4 MiB, single source 256 KiB, ZIP 1 MiB, expanded total
8 MiB, 100 files and 512 KiB per entry. Maximum 50 cases, 256 KiB per input
and 2 MiB total. IDs are 1–128 ASCII characters starting with an alphanumeric
and continuing with alphanumerics, underscores, dots, hyphens or colons.
The limits object accepts cpu_time_limit, wall_time_limit and memory_limit.
Wall time must be at least CPU time. The job budget includes preparation,
per-case wall budgets and five seconds per sandbox for overhead.

### Partial credit example

The application can grade an exact-byte question using the following
server-side example. The expected values stay local to the grader.
A failed execution counts as a failed case only after successful evaluation
completion. This example assumes equal weights.

```python
from base64 import b64decode

def percentage(response, expected):
    if response["status"] != "completed":
        raise ValueError("Review the evaluation before grading")
    rows = response["results"]
    if len(rows) != len(expected) or {row["id"] for row in rows} != set(expected):
        raise ValueError("Incomplete or inconsistent result set")
    passed = sum(
        row["status"] == "executed"
        and b64decode(row["stdout_base64"], validate=True) == expected[row["id"]]
        for row in rows
    )
    return 100 * passed / len(rows)
```
