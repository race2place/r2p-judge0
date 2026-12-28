#!/usr/bin/env python3
"""Native, evaluation-only benchmark. Never send credentials to another host."""
import argparse
import queue_metrics
import base64
import concurrent.futures
import json
import math
import os
import platform
import subprocess
import threading
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASE = "http://127.0.0.1:2359/evaluations"
SOURCES = {
    54: '#include <iostream>\nint main(){int n;std::cin>>n;std::cout<<n*2;}',
    62: 'class Main {public static void main(String[] a){System.out.print(new java.util.Scanner(System.in).nextInt()*2);}}',
    63: 'process.stdout.write(String(Number(require("fs").readFileSync(0,"utf8"))*2))',
    71: 'print(int(input())*2,end="")',
}


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def configuration():
    cpu_info = Path("/proc/cpuinfo").read_text().lower()
    hardware = " ".join(p.read_text().lower() for p in
                        (Path("/sys/class/dmi/id/sys_vendor"), Path("/sys/class/dmi/id/product_name")) if p.is_file())
    if "qemu" in hardware or "qemu" in cpu_info or "tcg" in cpu_info:
        raise SystemExit("QEMU emulation is for functional testing only")
    if Path("/sys/fs/cgroup/cgroup.controllers").exists():
        raise SystemExit("Native cgroup v1 is required")
    marker = Path("/etc/r2p-staging-host")
    if not marker.is_file() or marker.is_symlink() or marker.stat().st_uid != 0 or marker.stat().st_mode & 0o022:
        raise SystemExit("Require the root-owned staging identity")
    if marker.read_text().strip() != Path("/etc/machine-id").read_text().strip():
        raise SystemExit("Wrong staging host")
    if os.environ.get("DOCKER_HOST") or os.environ.get("DOCKER_CONTEXT"):
        raise SystemExit("Use the local Docker context")
    path = ROOT / "deploy/r2p/staging.env"
    if path.stat().st_mode & 0o077:
        raise SystemExit("Use a private staging environment file")
    settings = dict(line.split("=", 1) for line in path.read_text().splitlines()
                    if line and not line.startswith("#"))
    if subprocess.check_output(["docker", "info", "--format", "{{.CgroupVersion}}"], text=True).strip() != "1":
        raise SystemExit("Docker requires cgroup v1")
    if subprocess.check_output(["docker", "context", "show"], text=True).strip() != "default":
        raise SystemExit("Use the default local Docker context")
    return settings


def request(token, path, payload=None):
    client = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    body = None if payload is None else json.dumps(payload).encode()
    req = urllib.request.Request(BASE + path, data=body, headers={
        "X-R2P-Token": token, "Content-Type": "application/json"
    })
    with client.open(req, timeout=15) as response:
        return response.status, json.load(response)


def run_job(token, language, cases, limits, mode, isolation=False):
    body = {"schema_version": 1, "mode": mode, "language_id": language,
            "request_id": uuid.uuid4().hex, "source_code": SOURCES[language],
            "limits": limits, "test_cases": cases}
    if isolation:
        # Every suite embeds a distinct compile-time value. The same marker
        # must be creatable exactly once inside every fresh case directory.
        body["source_code"] = """#include <iostream>
#include <fcntl.h>
#include <unistd.h>
int main() {
  int fd = open("slot-probe", O_WRONLY | O_CREAT | O_EXCL, 0600);
  if (fd < 0) return 9;
  close(fd);
  int n;
  std::cin >> n;
  std::cout << "%s:" << n * 2;
}""" % body["request_id"]
    start = time.monotonic()
    status, job = request(token, "", body)
    if status != 202:
        raise RuntimeError("Unexpected admission status")
    while time.monotonic() - start < 900:
        _, result = request(token, "/" + job["token"])
        if result["status"] in ("queued", "running"):
            time.sleep(0.25)
            continue
        if result["status"] != "completed" or result["completed_count"] != len(cases):
            raise RuntimeError("Evaluation failed or incomplete")
        rows = result["results"]
        if len(rows) != len(cases):
            raise RuntimeError("Wrong result count")
        for case, row in zip(cases, rows):
            expected = str(int(case["stdin"]) * 2).encode()
            if isolation:
                expected = body["request_id"].encode() + b":" + expected
            if (row["id"] != case["id"] or row["status"] != "executed" or
                    base64.b64decode(row["stdout_base64"], validate=True) != expected):
                raise RuntimeError("Result mismatch")
        prep = result["compilation"]
        return {"request_id": body["request_id"], "elapsed": time.monotonic() - start, "prep_cpu": prep["cpu_time_seconds"],
                "case_cpu": sum(x["cpu_time_seconds"] for x in rows),
                "peak_kb": max([prep["memory_kb"]] + [x["memory_kb"] for x in rows])}
    raise TimeoutError("Job did not terminate")


def measure(token, language, count, limits, split, trial, isolation=False):
    cases = [{"id": str(i), "stdin": str(trial * count + i)} for i in range(count)]
    start = time.monotonic()
    jobs = []
    for batch in ([[case] for case in cases] if split else [cases]):
        jobs.append(run_job(token, language, batch, limits, "submit" if trial % 2 else "run", isolation))
    return {"request_ids": [j["request_id"] for j in jobs], "seconds": time.monotonic() - start, "jobs": len(jobs),
            "preparation_cpu": sum(j["prep_cpu"] for j in jobs),
            "execution_cpu": sum(j["case_cpu"] for j in jobs),
            "peak_kb": max(j["peak_kb"] for j in jobs)}


def host_sample(stop, samples):
    while not stop.is_set():
        data = Path("/proc/stat").read_text().splitlines()[0].split()[1:9]
        memory = Path("/proc/meminfo").read_text().splitlines()
        fields = {line.split(":")[0]: int(line.split()[1]) for line in memory}
        samples.append({"timestamp": time.time(), "cpu_ticks": list(map(int, data)),
                        "memory_used_kb": fields["MemTotal"] - fields["MemAvailable"],
                        "disk_used_bytes": (lambda fs: (fs.f_blocks - fs.f_bfree) * fs.f_frsize)(os.statvfs("/"))})
        stop.wait(1)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--language", type=int, choices=SOURCES, required=True)
    parser.add_argument("--cases", type=int, required=True)
    parser.add_argument("--samples", type=int, default=3)
    parser.add_argument("--concurrency", type=int, default=1)
    parser.add_argument("--compare", action="store_true", help="also measure individual evaluation requests")
    parser.add_argument("--workers", type=int, choices=(1, 2, 4, 6))
    parser.add_argument("--isolation", action="store_true", help="check private case files and per-suite artifacts")
    args = parser.parse_args()
    if args.isolation and (args.language != 54 or args.cases < 2 or args.compare):
        parser.error("Isolation checks require C++ suites with multiple cases")
    if not 1 <= args.samples <= 100 or not 1 <= args.concurrency <= min(64, args.samples):
        parser.error("Use 1–100 samples and at most 64 simultaneous requests")
    settings = configuration()
    token = settings["R2P_SERVICE_TOKEN"]
    if len(token) < 32 or len(settings["R2P_STAGE_ID"]) != 32:
        raise SystemExit("Invalid staging settings")
    _, caps = request(token, "/capabilities")
    if caps.get("stage_id") != settings["R2P_STAGE_ID"]:
        raise SystemExit("Staging identity mismatch")
    _, health = request(token, "/health")
    if health["running"] or health["queued"] or args.concurrency > health["client_capacity"]:
        raise SystemExit("Require an idle dedicated staging queue with enough capacity")
    if not 1 <= args.cases <= caps["max_cases"]:
        parser.error("Case count exceeds the configured policy")
    runtime = next(item for item in caps["languages"] if item["id"] == args.language)
    limits = runtime["defaults"].copy()
    prep = 60 if args.language == 62 else 30
    wall = (caps["max_job_seconds"] - prep - (args.cases + 1) * 5) / args.cases
    limits["wall_time_limit"] = min(limits["wall_time_limit"], math.floor(wall * 10) / 10)
    if limits["wall_time_limit"] < limits["cpu_time_limit"]:
        parser.error("Requested suite cannot fit the configured job budget")
    database, workers = queue_metrics.inventory()
    if args.workers and workers != args.workers:
        raise SystemExit("Worker count does not match the requested layout")
    if args.isolation and args.concurrency < workers:
        parser.error("Exercise every prepared worker concurrently")
    images = {}
    for target in ("worker", "api"):
        image = "r2p-judge0-%s:%s" % (target, settings["R2P_IMAGE_TAG"])
        images[target] = subprocess.check_output(["docker", "image", "inspect", image,
                                                  "--format", "{{.Id}}"], text=True).strip()
    report = {"workers": workers, "isolation": args.isolation, "images": images, "kernel": platform.release(), "cpus": os.cpu_count(), "image_tag": settings["R2P_IMAGE_TAG"],
              "language": args.language, "cases": args.cases, "concurrency": args.concurrency,
              "limits": limits, "capabilities": caps, "runs": []}
    path = ROOT / "deploy/r2p" / ("benchmark-" + uuid.uuid4().hex + ".json")
    for split in ([True, False] if args.compare else [False]):
        run = {"mode": "individual" if split else "multi", "samples": [], "host": [], "errors": []}
        report["runs"].append(run)
        stop = threading.Event()
        sampler = threading.Thread(target=host_sample, args=(stop, run["host"]))
        metrics = queue_metrics.Database(database)
        metrics.start()
        sampler.start()
        started = time.monotonic()
        try:
            with concurrent.futures.ThreadPoolExecutor(args.concurrency) as pool:
                for index in range(0, args.samples, args.concurrency):
                    group = [pool.submit(measure, token, args.language, args.cases, limits, split, trial, args.isolation)
                             for trial in range(index, min(index + args.concurrency, args.samples))]
                    for future in group:
                        run["samples"].append(future.result())
        except Exception as exc:
            run["errors"].append({"type": type(exc).__name__, "http_status": getattr(exc, "code", None)})
            raise
        finally:
            stop.set()
            run["elapsed"] = time.monotonic() - started
            sampler.join()
            try:
                metrics.finish(run)
                if args.isolation and (run["queue"]["workers_used"] != workers or run["queue"]["retries"]):
                    raise RuntimeError("Require clean evidence from every worker")
            except Exception as error:
                run["errors"].append({"telemetry": type(error).__name__})
            times = sorted(x["seconds"] for x in run["samples"])
            if times:
                run["mean_seconds"] = sum(times) / len(times)
                run["suites_per_second"] = len(times) / run["elapsed"]
                run["percentiles"] = {str(p): times[math.ceil(len(times)*p/100)-1] for p in (50, 95, 99)}
            if len(run["host"]) >= 2:
                first = run["host"][0]["cpu_ticks"]
                last = run["host"][-1]["cpu_ticks"]
                total = sum(last) - sum(first)
                idle = last[3] + last[4] - first[3] - first[4]
                if total > 0:
                    run["host_cpu_percent"] = 100 * (total - idle) / total
            if run["host"]:
                run["host_peak_used_kb"] = max(row["memory_used_kb"] for row in run["host"])
            with os.fdopen(os.open(path, os.O_CREAT | os.O_TRUNC | os.O_WRONLY | os.O_NOFOLLOW, 0o600), "w") as output:
                json.dump(report, output, indent=2)
            if any("telemetry" in error for error in run["errors"]):
                raise RuntimeError("Incomplete database telemetry: " + str(path))
    print(path)


if __name__ == "__main__":
    main()
