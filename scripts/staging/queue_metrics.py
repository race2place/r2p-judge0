"""Read-only telemetry for the dedicated staging database and its Docker cgroup."""
import json
import math
import re
import subprocess
import threading
from pathlib import Path

from layout import COUNTS

PROJECT = "r2p-judge0-staging"
SAMPLE = """
SELECT json_build_object(
    'time', extract(epoch from clock_timestamp()),
    'connections', numbackends, 'commits', xact_commit, 'rollbacks', xact_rollback,
    'blocks_read', blks_read, 'buffer_hits', blks_hit, 'temp_bytes', temp_bytes,
    'deadlocks', deadlocks, 'active_seconds', active_time / 1000,
    'lock_waiters', (SELECT count(*) FROM pg_stat_activity WHERE datname=current_database()
        AND wait_event_type='Lock'),
    'ungranted_locks', (SELECT count(*) FROM pg_locks WHERE NOT granted),
    'queued', (SELECT count(*) FROM evaluations WHERE status='queued'),
    'running', (SELECT count(*) FROM evaluations WHERE status='running')
) FROM pg_stat_database WHERE datname=current_database();
"""


def docker(*args, **options):
    return subprocess.check_output(["docker", *args], text=True, timeout=15, **options).strip()


def inventory():
    count = Path("/run/r2p-staging/workers").read_text().strip()
    if count not in COUNTS:
        raise RuntimeError("Invalid prepared worker count")
    ids = docker("ps", "-q", "--filter", "label=com.docker.compose.project=" + PROJECT).split()
    services = {}
    for cid in ids:
        service = docker("inspect", "--format", '{{index .Config.Labels "com.docker.compose.service"}}', cid)
        if service in services:
            raise RuntimeError("Unexpected staging replicas")
        services[service] = cid
    workers = ["worker"] + ["worker" + str(i) for i in range(2, int(count) + 1)]
    if set(services) != set(workers + ["api", "db"]):
        raise RuntimeError("Require the prepared staging services exclusively")
    for name in workers:
        if docker("inspect", "--format", "{{.State.Health.Status}}", services[name]) != "healthy":
            raise RuntimeError("Unhealthy worker")
    return services["db"], len(workers)


def summary(rows):
    times = sorted(row["ms"] for row in rows)
    if not times:
        raise RuntimeError("Missing claim timestamps")
    return {"jobs": len(times), "workers_used": len({row["owner"] for row in rows}),
            "retries": sum(row["attempt"] - 1 for row in rows),
            "mean_ms": sum(times) / len(times),
            "percentile_ms": {str(p): times[math.ceil(len(times)*p/100)-1] for p in (50, 95, 99)}}


class Database:
    def __init__(self, container):
        self.container = container
        self.stop = threading.Event()
        self.samples = []
        self.errors = []
        self.thread = threading.Thread(target=self.sample)

    def sql(self, query):
        result = docker("exec", "-i", self.container, "psql", "-XAtq", "-v", "ON_ERROR_STOP=1",
                        "-U", "r2p_stage", "-d", "r2p_stage", input="SET statement_timeout='3s';\n" + query)
        return json.loads(result)

    def sample(self):
        try:
            while not self.stop.is_set():
                point = self.sql(SAMPLE)
                self.samples.append(point)
                point["container"] = json.loads(docker("stats", "--no-stream", "--format",
                    '{"cpu":"{{.CPUPerc}}","memory":"{{.MemUsage}}","io":"{{.BlockIO}}"}', self.container))
                self.stop.wait(0.25)
        except Exception as exc:
            self.errors.append(type(exc).__name__)

    def start(self):
        self.samples.append(self.sql(SAMPLE))
        self.thread.start()

    def finish(self, run):
        self.stop.set()
        self.thread.join()
        run["postgres_samples"] = self.samples
        if self.errors:
            raise RuntimeError("Database sampler failed")
        self.samples.append(self.sql(SAMPLE))
        first, last = self.samples[0], self.samples[-1]
        run["postgres_delta"] = {key: last[key] - first[key] for key in
            ("commits", "rollbacks", "blocks_read", "buffer_hits", "temp_bytes", "deadlocks", "active_seconds")}
        run["lock_wait_samples"] = sum(bool(s["lock_waiters"] or s["ungranted_locks"]) for s in self.samples)
        ids = [item for suite in run["samples"] for item in suite.pop("request_ids")]
        if not ids:
            return
        if not all(re.fullmatch("[0-9a-f]{32}", item) for item in ids):
            raise ValueError("Invalid benchmark request ID")
        values = ",".join("'" + item + "'" for item in ids)
        rows = self.sql(f"""
            SELECT json_agg(json_build_object('ms', extract(epoch from claimed_at-created_at)*1000,
                'attempt', attempt, 'owner', worker_id))
            FROM evaluations WHERE request_id IN ({values}) AND status='completed' AND claimed_at IS NOT NULL;
        """)
        if not rows or len(rows) != len(ids) or any(not row["owner"] for row in rows):
            raise RuntimeError("Incomplete queue evidence")
        run["queue"] = summary(rows)
