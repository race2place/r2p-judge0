# Development benchmark

The offline VM runs Ubuntu kernel 5.15.0-217-generic on QEMU 6.2 software
emulation with two virtual CPUs and 2 GiB RAM. The worker uses Ruby 2.7.0,
Rails 6.1.7.7, Isolate 1.8.1 (ad39cc4), GCC 9.2.0, PostgreSQL 16.2 and
Redis 7.2.4. One process handles the jobs sequentially. The guest has no
network interface other than loopback.

Run `bash scripts/dev/r2p-vm scripts/dev/r2p-baseline` to measure five
individual legacy POST requests, each followed by a synchronous Resque
reserve and job execution. Inputs 0 through 4 produce 0, 2, 4, 6 and 8.
The clock starts before each POST and stops after checking the persisted
result. This includes Rails, database, Redis, compilation and cleanup.

| Case | CPU seconds | Program wall seconds | Total seconds |
| --- | ---: | ---: | ---: |
| 0 | 0.106 | 0.116 | 11.113 |
| 1 | 0.100 | 0.102 | 8.459 |
| 2 | 0.134 | 0.133 | 8.485 |
| 3 | 0.098 | 0.098 | 7.720 |
| 4 | 0.090 | 0.089 | 7.842 |

All five outputs matched. Total elapsed time was 43.619 seconds. Each
legacy job invoked the compiler. This single sample cannot establish
production throughput or a recommended worker count.

The standalone C++ runner completed the same five inputs in 8.565 seconds
with one compiler invocation and five executions. The test instrumented
the sandbox invocation boundary using Ruby TracePoint. This timing excludes
the HTTP and database overhead included in the legacy result. The two numbers
therefore do not establish an end-to-end speedup. Run the guest with
`bash scripts/dev/r2p-vm scripts/dev/r2p-cpp` to reproduce the runner test.

## Local HTTP samples

The isolated Compose service binds localhost port 2359. QEMU runs one
evaluation worker. The client checks every output and ID and polls at
one-second intervals. Each row uses a new request ID and a fresh C++
program with five inputs. The benchmark starts before POST and stops
after polling and validating the terminal response.

| Client concurrency | Samples | Jobs/s | Mean CPU per job | p50 | p95 | p99 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 3 | 0.1343 | 5.054 s | 7.713 s | 7.957 s | 7.957 s |
| 4 | 4 | 0.1468 | 5.191 s | 15.984 s | 27.240 s | 27.240 s |

Both runs passed all output checks. These are nearest-rank percentiles
from very small samples. Queueing increased the completion time with
four clients. The local test worker should stay at one concurrent job per
guest. The observed times depend heavily on software emulation.

```bash
python3 scripts/dev/r2p-benchmark --language 54 --cases 5 --samples 3 --workers 1
python3 scripts/dev/r2p-benchmark --language 54 --cases 5 --samples 4 --workers 4
```

The legacy measurement ran in a separate VM boot using in-process requests.
The HTTP samples include polling and a different synthetic C++ program.
The results establish compile-count reduction and basic throughput.
A matched baseline, production host measurements and representative bursts
are still required for a release decision.

## Runtime matrix

Single samples use one client and one evaluation worker. All reported
outputs were compared against the expected result. The default 50-case
Python request was rejected because the aggregate wall budget exceeded
600 seconds. The benchmark now requests a 5.5-second wall limit for
50 cases to fit within the same admission policy.

| Runtime | Cases | Elapsed seconds | CPU seconds |
| --- | ---: | ---: | ---: |
| C++ | 1 | 5.490 | 3.971 |
| C++ | 5 | 6.600 | 4.227 |
| C++ | 20 | 10.095 | 4.759 |
| C++ | 50 | 17.529 | 5.954 |
| Python | 1 | 2.366 | 0.761 |
| Python | 5 | 4.598 | 1.867 |
| Python | 20 | 10.043 | 4.658 |
| Python | 50 | 28.777 | 13.101 |
| Node | 1 | 3.382 | 1.746 |
| Node | 5 | 7.864 | 5.767 |
| Node | 20 | 27.484 | 21.492 |
| Node | 50 | 59.004 | 47.771 |
| Java | 1 | 9.675 | 11.332 |
| Java | 5 | 15.560 | 18.617 |
| Java | 20 | 59.753 | 43.600 |
| Java | 50 | 96.859 | 113.001 |

The 50-case Python sample overlapped the Java benchmark. It includes
queue wait and should be treated as a mixed workload sample. Java and Node
CPU costs include repeated runtime startup. The slower JVM startup under
software emulation is a significant bottleneck for this fixture.

Java at 50 cases completed in 96.859 seconds with 113.001 CPU seconds.
The VM has two virtual CPUs, so aggregated CPU can exceed elapsed time.
The matrix includes one sample for each of the 16 runtime and case-count
combinations. At 50 cases, the default Python budget caused HTTP 422.
The bounded retry passed. The 50-case Java and Node runs used the
explicit 5.5-second case wall budget. Repeated samples, host CPU, RAM
and disk peaks, overload testing and a matched baseline are outstanding.
