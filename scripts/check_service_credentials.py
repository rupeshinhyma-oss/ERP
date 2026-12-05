"""
Check that ERP_Main and the spoke ERPs (Yinglima, Inhyma) hold matching service credentials -- WITHOUT printing them.

Both directions are checked, exactly the way the code decides:
  * spoke -> ERP_Main (switching into an ERP, central sign-in, sign-out, password/profile sync):
      the spoke tries ERP_MAIN_SERVICE_CREDENTIAL, ERP_MAIN_SERVICE_CREDENTIAL_PREVIOUS, FEDERATION_SERVICE_CREDENTIAL;
      ERP_Main accepts ERP_MAIN_TO_<ERP>_SERVICE_CREDENTIAL (+ _PREVIOUS), or FEDERATION_SERVICE_CREDENTIAL only when
      that ERP has no credential of its own.
  * ERP_Main -> spoke (provisioning, access sync, sign-out fan-out):
      ERP_Main sends ERP_MAIN_TO_<ERP>_SERVICE_CREDENTIAL (else FEDERATION_SERVICE_CREDENTIAL);
      the spoke accepts ERP_MAIN_SERVICE_CREDENTIAL, its _PREVIOUS, FEDERATION_SERVICE_CREDENTIAL, PEER_SERVICE_CREDENTIALS.

Usage (from the ERP folder):
    python scripts/check_service_credentials.py
    python scripts/check_service_credentials.py --root D:\\path\\to\\ERP

Real environment variables override .env values (as on Render): set CHECK_IGNORE_ENVIRONMENT=1 to look at the files only.
Exit code 0 = everything matches, 1 = at least one direction will be refused.
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

SPOKES = {"yinglima": "Yinglima_ERP", "inhyma": "Inhyma_ERP"}
KEYS = (
    "ERP_MAIN_SERVICE_CREDENTIAL",
    "ERP_MAIN_SERVICE_CREDENTIAL_PREVIOUS",
    "FEDERATION_SERVICE_CREDENTIAL",
    "PEER_SERVICE_CREDENTIALS",
    "ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL",
    "ERP_MAIN_TO_YINGLIMA_SERVICE_CREDENTIAL_PREVIOUS",
    "ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL",
    "ERP_MAIN_TO_INHYMA_SERVICE_CREDENTIAL_PREVIOUS",
)


def read_env(path: Path) -> dict[str, str]:
    """Parse KEY=VALUE lines like python-dotenv does for these keys (a later duplicate wins)."""
    values: dict[str, str] = {}
    if path.is_file():
        for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            if line.startswith("export "):
                line = line[7:].strip()
            key, value = line.split("=", 1)
            key, value = key.strip(), value.strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
                value = value[1:-1]
            elif " #" in value:
                value = value.split(" #", 1)[0].rstrip()
            values[key] = value
    if os.environ.get("CHECK_IGNORE_ENVIRONMENT") != "1":
        for key in KEYS:
            if key in os.environ:
                values[key] = os.environ[key]
    return values


def usable(value: str | None) -> bool:
    return bool(value and value.strip() and "CHANGE-ME" not in value)


def spoke_sends(env: dict[str, str]) -> list[tuple[str, str]]:
    out: list[tuple[str, str]] = []
    for name in ("ERP_MAIN_SERVICE_CREDENTIAL", "ERP_MAIN_SERVICE_CREDENTIAL_PREVIOUS", "FEDERATION_SERVICE_CREDENTIAL"):
        value = (env.get(name) or "").strip()
        if usable(value) and value not in [v for _, v in out]:
            out.append((name, value))
    return out


def spoke_accepts(env: dict[str, str]) -> list[str]:
    out = [
        (env.get(n) or "").strip()
        for n in ("ERP_MAIN_SERVICE_CREDENTIAL", "ERP_MAIN_SERVICE_CREDENTIAL_PREVIOUS", "FEDERATION_SERVICE_CREDENTIAL")
    ]
    out += [p.strip() for p in (env.get("PEER_SERVICE_CREDENTIALS") or "").split(",")]
    return [v for v in out if usable(v)]


def main_accepts(env: dict[str, str], key: str) -> list[tuple[str, str]]:
    up = key.upper()
    out = []
    for name in (f"ERP_MAIN_TO_{up}_SERVICE_CREDENTIAL", f"ERP_MAIN_TO_{up}_SERVICE_CREDENTIAL_PREVIOUS"):
        value = (env.get(name) or "").strip()
        if usable(value):
            out.append((name, value))
    if not out and usable(env.get("FEDERATION_SERVICE_CREDENTIAL")):
        out.append(("FEDERATION_SERVICE_CREDENTIAL", env["FEDERATION_SERVICE_CREDENTIAL"].strip()))
    return out


def main_sends(env: dict[str, str], key: str) -> tuple[str, str] | None:
    name = f"ERP_MAIN_TO_{key.upper()}_SERVICE_CREDENTIAL"
    if usable(env.get(name)):
        return name, env[name].strip()
    if usable(env.get("FEDERATION_SERVICE_CREDENTIAL")):
        return "FEDERATION_SERVICE_CREDENTIAL", env["FEDERATION_SERVICE_CREDENTIAL"].strip()
    return None


def check(root: Path) -> int:
    main_env_path = root / "ERP_Main" / "backend" / ".env"
    if not main_env_path.is_file():
        print(f"ERP_Main .env not found at {main_env_path}")
        return 1
    main_env = read_env(main_env_path)
    problems = 0
    for key, folder in SPOKES.items():
        env_path = root / folder / "backend" / ".env"
        print(f"\n=== {folder} ({key})")
        if not env_path.is_file():
            print(f"  skipped: {env_path} not found")
            continue
        spoke_env = read_env(env_path)

        # spoke -> ERP_Main
        sends = spoke_sends(spoke_env)
        accepted = main_accepts(main_env, key)
        hit = next(((s_name, a_name) for s_name, s_val in sends for a_name, a_val in accepted if s_val == a_val), None)
        if not sends:
            print(f"  {folder} -> ERP_Main : REFUSED - {folder} has no usable credential (all empty or CHANGE-ME).")
            problems += 1
        elif not accepted:
            print(f"  {folder} -> ERP_Main : REFUSED - ERP_Main has no credential for '{key}'. "
                  f"Set ERP_MAIN_TO_{key.upper()}_SERVICE_CREDENTIAL in ERP_Main/backend/.env.")
            problems += 1
        elif hit is None:
            print(f"  {folder} -> ERP_Main : REFUSED - none of {', '.join(n for n, _ in sends)} matches "
                  f"{', '.join(n for n, _ in accepted)} in ERP_Main.")
            print(f"      Fix: set ERP_MAIN_SERVICE_CREDENTIAL in {folder}/backend/.env to the value of "
                  f"{accepted[0][0]} in ERP_Main/backend/.env.")
            problems += 1
        else:
            first = sends[0][0]
            note = "" if hit[0] == first else f"  (note: {first} is tried first and refused; tidy it up to save a round trip)"
            print(f"  {folder} -> ERP_Main : OK - {folder} {hit[0]} = ERP_Main {hit[1]}{note}")

        # ERP_Main -> spoke
        sent = main_sends(main_env, key)
        if sent is None:
            print(f"  ERP_Main -> {folder} : REFUSED - ERP_Main has nothing to send to '{key}'.")
            problems += 1
        elif sent[1] in spoke_accepts(spoke_env):
            print(f"  ERP_Main -> {folder} : OK - ERP_Main {sent[0]} is accepted by {folder}")
        else:
            print(f"  ERP_Main -> {folder} : REFUSED - {folder} does not accept ERP_Main's {sent[0]}.")
            problems += 1

    print("\nAll service credentials match." if problems == 0 else f"\n{problems} problem(s) found (no secrets were printed).")
    return 0 if problems == 0 else 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=str(Path(__file__).resolve().parent.parent), help="The ERP folder")
    sys.exit(check(Path(parser.parse_args().root)))
