"""Render explicit service slots from the existing single-worker Compose model."""
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parents[2] / "deploy/r2p/compose.yml"
COUNTS = ("1", "2", "4", "6")


def render(count):
    if count not in COUNTS:
        raise ValueError("Choose 1, 2, 4 or 6 workers")
    base = BASE.read_text()
    prefix, worker = base.split("\n  worker:\n")
    worker, footer = worker.split("\nnetworks:\n")
    # Preserve slot zero's project volume, Isolate UID and recovery journal.
    services = [prefix, "  worker:\n" + worker]
    for slot in range(1, int(count)):
        suffix = f"-{slot}"
        service = worker.replace("worker_state:", f"worker_state_{slot}:")
        service = service.replace("/run/r2p-staging/boxes", "/run/r2p-staging/boxes" + suffix)
        service = service.replace("/r2p-judge0-staging", "/r2p-judge0-staging" + suffix)
        service = service.replace('R2P_BOX_ID: "0"', f'R2P_BOX_ID: "{slot}"')
        if (service.count("/r2p-judge0-staging" + suffix + "\n") != 3 or
                f"worker_state_{slot}:/run/r2p" not in service or
                f"/boxes{suffix}:" not in service or f'R2P_BOX_ID: "{slot}"' not in service):
            raise ValueError("Unexpected staging worker layout")
        services.append(f"  worker{slot + 1}:\n" + service)
        footer += f"  worker_state_{slot}: {{}}\n"
    return "\n".join(services) + "\nnetworks:\n" + footer


if __name__ == "__main__":
    print(render(sys.argv[1]), end="")
