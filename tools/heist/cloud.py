"""Rockstar's published heist missions, fetched anonymously from their public cloud (Joe's OK, 2026-11-20).

    python -I tools/heist/cloud.py resolve ID [ID...]        # ask the job-details API about each ID
    python -I tools/heist/cloud.py resolve --all             # every candidate ID from Rockstar's source (probe.py ids)
    python -I tools/heist/cloud.py show ID                   # print a saved details answer
    python -I tools/heist/cloud.py list                      # what the saved details point at: file URL and size (HEAD only)
    python -I tools/heist/cloud.py fetch ID [ID...] | --all  # download the mission files the list found
    python -I tools/heist/cloud.py photos [ID...]            # each published copy's photo (the board's pictures)

`resolve` saves raw/cloud/details/ID.json, `fetch` saves raw/cloud/missions/ID.json.
Rules: no sign-in, no cookies, a generic user agent, at most one request a second. Everything that comes back is
untrusted: it is only parsed as JSON (never run) and saved under raw/cloud/. Run it with `python -I`.
"""
import json
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
RAW = HERE / "raw" / "cloud"
DETAILS = RAW / "details"
MISSIONS = RAW / "missions"
LIST = RAW / "list.json"

API = "https://scapi.rockstargames.com/ugc/mission/details?title=gtav&contentId={}"
FILES = "https://prod.cloud.rockstargames.com/ugc/gta5mission/"
HEADERS = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
    "Accept": "application/json, text/plain, */*",
    "X-Requested-With": "XMLHttpRequest",
    "X-AMC": "true",
}
GAP = 1.0  # seconds between requests
_last = [0.0]


def request(url: str, method: str = "GET", limit: int = 64 << 20):
    """(status, headers, body bytes); never raises for an HTTP error status."""
    wait = _last[0] + GAP - time.monotonic()
    if wait > 0:
        time.sleep(wait)
    _last[0] = time.monotonic()
    req = urllib.request.Request(url, method=method, headers=HEADERS)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, dict(r.headers), (r.read(limit) if method == "GET" else b"")
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers or {}), (e.read(4096) if method == "GET" else b"")


def candidate_ids() -> dict:
    sys.path.insert(0, str(HERE))
    from probe import candidates  # noqa: E402  (our own module; reads Rockstar's source for IDs)
    return candidates()


def ids_from(args: list) -> list:
    return sorted(candidate_ids()) if args == ["--all"] else args


def resolve(ids: list, platform: str = "") -> None:
    DETAILS.mkdir(parents=True, exist_ok=True)
    for cid in ids:
        status, headers, body = request(API.format(cid) + (f"&platform={platform}" if platform else ""))
        try:
            data = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            print(cid, status, "not JSON:", body[:300])
            continue
        (DETAILS / f"{cid}.json").write_bytes((json.dumps(data, indent=2, sort_keys=True) + "\n").encode("utf-8"))
        content = data.get("content") if isinstance(data, dict) else None
        if isinstance(content, dict):
            print(cid, status, "|", content.get("name"), "|", content.get("type"), "| v", content.get("version"),
                  "|", content.get("imgSrc") or content.get("imgUrl"))
        else:
            print(cid, status, "|", json.dumps(data)[:300])


NAMES = ["0_0_en.json", "1_0_en.json", "2_0_en.json", "0_1_en.json", "1_1_en.json", "0_0.json"]


def published() -> dict:
    """Published content ID -> its details (name, image URL...) and the IDs from Rockstar's source that resolved to it."""
    out = {}
    for path in sorted(DETAILS.glob("*.json")):
        content = json.loads(path.read_text(encoding="utf-8")).get("content")
        if not isinstance(content, dict) or not str(content.get("imgSrc", "")).startswith(FILES):
            continue
        row = out.setdefault(content["id"], {"name": content.get("name"), "type": content.get("type"),
                                             "platform": content.get("platform"), "created": content.get("createdDate"),
                                             "base": content["imgSrc"].rsplit("/", 1)[0] + "/", "from": []})
        row["from"].append(path.stem)
    return out


def find_files(args: list) -> None:
    """HEAD the likely mission-file names next to each published copy's image; record the first that exists."""
    found = json.loads(LIST.read_text(encoding="utf-8")) if LIST.exists() else {}
    for pub, row in published().items():
        if args and pub not in args and not set(args) & set(row["from"]):
            continue
        tried = []
        for name in NAMES:
            status, headers, _ = request(row["base"] + name, "HEAD")
            tried.append(f"{name}:{status}")
            if status == 200:
                found[pub] = {**{k: v for k, v in row.items() if k != "base"}, "url": row["base"] + name,
                              "size": int(headers.get("Content-Length") or 0), "contentType": headers.get("Content-Type")}
                break
        print(pub, "|", row["name"], "|", " ".join(tried), "|", found.get(pub, {}).get("size", "-"), "bytes")
    LIST.write_bytes((json.dumps(found, indent=2, sort_keys=True) + "\n").encode("utf-8"))


def fetch(args: list) -> None:
    """Download the files `list` found (all, or the given published or source IDs). Saved byte for byte, once they parse as JSON."""
    found = json.loads(LIST.read_text(encoding="utf-8"))
    MISSIONS.mkdir(parents=True, exist_ok=True)
    for pub, row in sorted(found.items(), key=lambda kv: kv[1]["name"]):
        if args != ["--all"] and pub not in args and not set(args) & set(row["from"]):
            continue
        out = MISSIONS / f"{pub}.json"
        if out.exists():
            print(pub, row["name"], "already here")
            continue
        status, _, body = request(row["url"], limit=8 << 20)
        try:
            data = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as e:
            print(pub, row["name"], status, "not JSON:", e)
            continue
        if not isinstance(data, dict) or "mission" not in data:
            print(pub, row["name"], status, "unexpected shape:", list(data)[:10] if isinstance(data, dict) else type(data).__name__)
            continue
        out.write_bytes(body)
        print(pub, row["name"], status, len(body), "bytes, sections:", ",".join(sorted(data["mission"])))


PHOTOS = RAW / "photos"
PHOTO_LIMIT = 2 << 20  # bytes; theirs are small JPEGs


def photos(args: list) -> None:
    """Each published copy's own photo (its details' imgSrc, the picture their board downloads per mission with
    DOWNLOAD_PHOTO_FOR_FMMC_LITE), saved byte for byte once it starts as a JPEG. build.py turns them into the board's
    textures (re-encoded by Pillow, never used as they came)."""
    PHOTOS.mkdir(parents=True, exist_ok=True)
    for path in sorted(DETAILS.glob("*.json")):
        content = json.loads(path.read_text(encoding="utf-8")).get("content")
        if not isinstance(content, dict):
            continue
        pub, src = content.get("id"), str(content.get("imgSrc") or "")
        if not src.startswith(FILES) or not src.endswith(".jpg") or (args and pub not in args and path.stem not in args):
            continue
        out = PHOTOS / f"{pub}.jpg"
        if out.exists():
            continue
        status, headers, body = request(src, limit=PHOTO_LIMIT)
        if status != 200 or not body.startswith(b"\xff\xd8\xff"):
            print(pub, content.get("name"), status, "not a JPEG:", headers.get("Content-Type"), len(body))
            continue
        out.write_bytes(body)
        print(pub, "|", content.get("name"), "|", status, len(body), "bytes")


SEARCH = "https://scapi.rockstargames.com/search/mission?title=gtav&platform={}&searchTerm={}&pageIndex=0&pageSize=30"


def search(term: str, platform: str) -> None:
    status, _, body = request(SEARCH.format(platform, urllib.parse.quote(term)))
    try:
        data = json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        print(status, "not JSON:", body[:300])
        return
    content = data.get("content") if isinstance(data, dict) else None
    items = content.get("items") if isinstance(content, dict) else None
    if not isinstance(items, list):
        print(status, json.dumps(data)[:600])
        return
    print(status, len(items), "results")
    for it in items:
        print(" ", it.get("id"), "|", it.get("name"), "|", it.get("type"), "|", it.get("category"), "|", it.get("platform"),
              "|", it.get("imgSrc"))


def show(cid: str) -> None:
    print((DETAILS / f"{cid}.json").read_text(encoding="utf-8")[:6000])


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "resolve":
        platform = ""
        if "--platform" in args:
            i = args.index("--platform")
            platform = args[i + 1]
            del args[i:i + 2]
        resolve(ids_from(args), platform)
    elif cmd == "show":
        show(args[0])
    elif cmd == "list":
        find_files(args)
    elif cmd == "fetch":
        fetch(args)
    elif cmd == "photos":
        photos(args)
    elif cmd == "search":
        search(args[0], args[1] if len(args) > 1 else "pc")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
