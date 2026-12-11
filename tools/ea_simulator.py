"""EA simulator: behaves like the MQL5 Controller EA so the backend can be tested without MT5.

Usage:
  python tools/ea_simulator.py --token <TERMINAL_TOKEN> [--url http://127.0.0.1:8000] [--key API_KEY]
"""

import argparse
import random
import time

import httpx


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:8000")
    ap.add_argument("--key", default="dev-mt5-secret-key-2026")
    ap.add_argument("--token", required=True)
    ap.add_argument("--login", default="900001")
    args = ap.parse_args()

    headers = {"X-API-Key": args.key, "X-Terminal-Token": args.token}
    prices = {"XAUUSD": 2650.0, "BTCUSD": 65000.0, "EURUSD": 1.0850}
    watch: list[str] = []
    algo = True
    last_hb = 0.0

    with httpx.Client(base_url=args.url, headers=headers, timeout=4) as c:
        while True:
            try:
                if time.time() - last_hb >= 5:
                    r = c.post("/api/mt5/heartbeat", json={
                        "account_login": args.login, "account_name": "Simulated",
                        "broker": "SimBroker", "server": "Sim-Demo", "currency": "USD",
                        "balance": 10000, "equity": 10000 + random.uniform(-50, 50),
                        "algo_enabled": algo})
                    r.raise_for_status()
                    body = r.json()
                    watch = body["watch_symbols"]
                    last_hb = time.time()
                    print("heartbeat ok, watching", watch)
                    for cmd in body.get("commands", []):
                        algo = cmd["type"] == "ALGO_ON"  # execute (idempotent)
                        c.post("/api/mt5/commands/ack", json={
                            "command_id": cmd["id"], "success": True,
                            "algo_enabled": algo, "message": ""}).raise_for_status()
                        print(f"executed {cmd['type']} -> algo={'ON' if algo else 'OFF'}")
                ticks = []
                for s in watch:
                    base = prices.setdefault(s, 100.0)
                    base *= 1 + random.uniform(-0.0004, 0.0004)
                    prices[s] = base
                    ticks.append({"symbol": s, "bid": round(base, 5), "ask": round(base * 1.0001, 5),
                                  "time": int(time.time())})
                if ticks:
                    c.post("/api/mt5/ticks", json={"ticks": ticks}).raise_for_status()
            except Exception as exc:  # emulate EA retry behaviour
                print("backend unreachable, retrying:", exc)
            time.sleep(1)


if __name__ == "__main__":
    main()
