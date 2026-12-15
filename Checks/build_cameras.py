#!/usr/bin/env python3
"""Build ModelYDash/cameras.json from the National Police Agency open dataset 測速執法設置點.

Usage:
  python3 Checks/build_cameras.py              # download the latest CSV via data.gov.tw (dataset 7320)
  python3 Checks/build_cameras.py cams.csv 2026-12-14   # a CSV downloaded from data.gov.tw, and its date

The app bundles the JSON and works offline. Source: 內政部警政署, 政府資料開放授權條款第1版.
"""
import collections
import csv
import io
import json
import re
import sys
import urllib.request
from pathlib import Path

DATASET_API = "https://data.gov.tw/api/v2/rest/dataset/7320"
OUT = Path(__file__).resolve().parent.parent / "ModelYDash" / "cameras.json"

COMPASS = {"北": 0, "東北": 45, "東": 90, "東南": 135, "南": 180, "西南": 225, "西": 270, "西北": 315}
POINT = "(東北|東南|西北|西南|東|西|南|北)"


def headings(direct: str, address: str) -> list:
    """Travel headings (degrees) the camera enforces; [] means any direction."""
    s = direct.replace("（", "(").replace("）", ")").strip()
    core = s.split("(")[0].strip()
    # Two-way markers anywhere ("東往西(雙向)", "南北相向").
    if any(word in s for word in ("雙向", "相向", "南北向", "東西向")) or core in ("南北", "往南北"):
        if "南" in core and "北" in core:
            return [0, 180]
        if "東" in core and "西" in core:
            return [90, 270]
        return []
    # "北向南" / "西南往東北": from A towards B -> heading B. Several ("南向北 ... 北向南") -> all of them.
    found = sorted({COMPASS[b] for _, b in re.findall(POINT + r"\s*(?:向|往)\s*" + POINT, s)})
    if found:
        return found
    if "南下" in core:
        return [180]
    if "北上" in core:
        return [0]
    # "南向", "往北", "西向(區間測速)", "介壽路往北", "往南方向"; not place names such as "往南崁方向".
    m = re.search(r"^(?:往|向)?" + POINT + r"(?:向|行|下|上)?(?:車道|方向)?$", core) or \
        re.search(r"往" + POINT + r"(?:下|上)?(?:方向)?$", core)
    if m:
        return [COMPASS[m.group(1)]]
    # Direction missing or given as a place name ("往大溪方向"): try the address, else any direction.
    m = re.search(r"(?:國道|快速|台|省道).*?" + POINT + r"向\s*\d", address)
    if m:
        return [COMPASS[m.group(1)]]
    return []


def kind(direct: str, address: str) -> str:
    text = direct + address
    if "區間" in text:
        return "section"
    if "紅燈" in text:
        return "redLight"
    return "speed"


def decimals(value: str) -> int:
    return len(value.split(".")[1]) if "." in value else 0


def download() -> tuple:
    meta = json.load(urllib.request.urlopen(DATASET_API, timeout=60))
    result = meta.get("result", meta)
    url = next(d["resourceDownloadUrl"] for d in result["distribution"] if d.get("resourceFormat") == "CSV")
    data = urllib.request.urlopen(url, timeout=120).read().decode("utf-8-sig")
    return data, str(result.get("modifiedDate") or result.get("updateDate") or "")[:10]


def main() -> None:
    if len(sys.argv) > 1:
        text = Path(sys.argv[1]).read_text(encoding="utf-8-sig")
        date = sys.argv[2] if len(sys.argv) > 2 else ""
    else:
        text, date = download()
    rows = list(csv.DictReader(io.StringIO(text)))
    rows = [r for r in rows if r["CityName"] != "設置縣市"]  # second header row (Chinese labels)

    by_coord = collections.defaultdict(set)
    for r in rows:
        by_coord[(r["Longitude"], r["Latitude"])].add(r["Address"].strip())

    cameras, stats = [], collections.Counter()
    for r in rows:
        lat, lon = float(r["Latitude"]), float(r["Longitude"])
        if not (21.8 <= lat <= 26.5 and 118.0 <= lon <= 122.1):
            stats["dropped: outside Taiwan"] += 1
            continue
        direct, address = r["direct"].strip(), r["Address"].strip()
        heads = headings(direct, address)
        limit = int(r["limit"]) if r["limit"].strip().isdigit() else None
        camera = {
            "lat": round(lat, 6), "lon": round(lon, 6),
            "limit": limit,
            "kind": kind(direct, address),
            "headings": heads,
            "highway": r["CityName"].startswith("國道"),
            # Same coordinates as a camera at a different address: at least one of them is misplaced.
            "suspect": len(by_coord[(r["Longitude"], r["Latitude"])]) > 1,
            "coarse": min(decimals(r["Longitude"]), decimals(r["Latitude"])) <= 3,
            "address": f'{r["CityName"]}{address}' if not address.startswith(r["CityName"]) else address,
        }
        cameras.append(camera)
        stats["kind: " + camera["kind"]] += 1
        stats["headings: " + ("any" if not heads else "two" if len(heads) == 2 else "one")] += 1
        stats["suspect"] += camera["suspect"]
        stats["coarse"] += camera["coarse"]

    payload = {
        "source": "內政部警政署 測速執法設置點（政府資料開放平臺 dataset 7320）",
        "license": "政府資料開放授權條款第1版",
        "date": date,
        "cameras": cameras,
    }
    OUT.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"wrote {OUT.name}: {len(cameras)} cameras, data date {date or 'unknown'}")
    for key, value in sorted(stats.items()):
        print(f"  {key}: {value}")


if __name__ == "__main__":
    main()
