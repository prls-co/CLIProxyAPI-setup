# TEST-029
"""Check the v8 management contract without consuming the live usage queue."""
import http.client
import json
from pathlib import Path
import shlex
import sys


def get(port, path, key):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    try:
        conn.request("GET", path, headers={"Authorization": "Bearer " + key})
        response = conn.getresponse()
        if response.status != 200:
            raise RuntimeError(f"management read failed on {path} (HTTP {response.status})")
        return json.load(response)
    finally:
        conn.close()


def main():
    env = Path(__file__).resolve().parents[2] / ".env"
    # Only the two private management routes are used. Never print their payloads.
    keys = {}
    with env.open() as lines:
        for line in lines:
            name, _, value = line.removeprefix("export ").partition("=")
            if name.strip() in ("CPA_MANAGEMENT_KEY", "CPAMP_ADMIN_KEY"):
                keys[name.strip()] = shlex.split(value)[0]

    def cpa(path):
        return get(8317, "/v8/management/" + path, keys["CPA_MANAGEMENT_KEY"])

    def manager(path):
        return get(18317, path, keys["CPAMP_ADMIN_KEY"])

    usage = cpa("config/observability/usage")
    settings = manager("/v0/management/config")
    for name in ("usage-statistics-enabled", "redis-usage-queue-retention-seconds"):
        if settings[name] != usage[name]:
            raise RuntimeError("usage configuration disagrees")
    if usage["usage-statistics-enabled"] is not True or "management" in settings:
        raise RuntimeError("unexpected Manager Plus configuration projection")
    credentials = cpa("credentials")["files"]
    projected = manager("/v0/management/auth-files")["files"]
    def identities(rows):
        return sorted((row["provider"], row["name"]) for row in rows)
    if not credentials or identities(projected) != identities(credentials):
        raise RuntimeError("credential projection disagrees")
    status = manager("/status")
    collector = status["collector"]
    if collector["collector"] != "running" or collector.get("lastError"):
        raise RuntimeError("usage collector is unhealthy")
    maintenance = status.get("databaseMaintenance") or {}
    if maintenance.get("required") or maintenance.get("performanceDegraded"):
        raise RuntimeError(
            "Manager Plus database maintenance required (run scripts/cpamp-cleanup-derived.sh)"
        )
    print(json.dumps({
        "test": "TEST-029", "status": "pass", "credentials": len(credentials),
        "collectorRunning": True,
        "databaseMaintenanceRequired": False,
        "events": status["events"],
        "inFlight": cpa("observability/requests/in-flight")["in_flight"],
    }))


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        sys.exit("TEST-029 failed: " + (str(exc) if isinstance(exc, RuntimeError) else type(exc).__name__))
