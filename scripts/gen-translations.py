#!/usr/bin/env python3
"""Generate the ODM translation assets (assets/i18n/<code>.json).

The single source of truth is the English map in
`lib/l10n/odm_strings.dart` (the `_en` constant). Arabic stays hand-written
in the same file; every other language is machine-translated once and
committed as JSON so the app never needs a network call at runtime.

Usage:
    python3 scripts/gen-translations.py                # all missing languages
    python3 scripts/gen-translations.py --force        # regenerate everything
    python3 scripts/gen-translations.py --only de,fr   # refresh a subset
    python3 scripts/gen-translations.py --check        # verify key parity

Notes:
    * Placeholders like `{0}` are protected: if a translation loses one, the
      English string is kept for that key.
    * Uses the public Google Translate web endpoint (no API key). Failures
      fall back to English so the app still works.
    * Re-run after adding strings; existing files are overwritten.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "mobile", "flutter_app")
STRINGS = os.path.join(APP, "lib", "l10n", "odm_strings.dart")
OUT_DIR = os.path.join(APP, "assets", "i18n")

# Registry codes (must match lib/l10n/languages.dart). ar/en are hand-written,
# en_GB reuses the English map at runtime, so none of them gets a file here.
LANGUAGES = [
    "af", "am", "ar", "as", "az", "be", "bg", "bn", "bo", "bs", "ca", "cs",
    "cy", "da", "de", "el", "en", "en_GB", "es", "es_419", "et", "eu", "fa",
    "fi", "fil", "fr", "ga", "gl", "gsw", "gu", "he", "hi", "hr", "hu", "hy",
    "id", "is", "it", "ja", "ka", "kk", "km", "kn", "ko", "ky", "lo", "lt",
    "lv", "mk", "ml", "mn", "mr", "ms", "my", "nb", "ne", "nl", "no", "or",
    "pa", "pl", "ps", "pt", "pt_BR", "ro", "ru", "si", "sk", "sl", "sq", "sr",
    "sr_Latn", "sv", "sw", "ta", "te", "th", "tl", "tr", "ug", "uk", "ur",
    "uz", "vi", "zh", "zh_Hant", "zu",
]

# Google Translate target codes (differ for a few locales).
TARGETS = {
    "fil": "tl",
    "gsw": "de",
    "nb": "no",
    "es_419": "es",
    "pt_BR": "pt",
    "sr_Latn": "sr-Latn",
    "zh": "zh-CN",
    "zh_Hant": "zh-TW",
}

BATCH = 40
SLEEP = 0.35
TIMEOUT = 30
RETRIES = 5
WORKERS = 3

# The batched endpoint Google Translate's own web app calls. It accepts plain
# text (HTML-escaped on the way in/out) and is far gentler on rate limits than
# firing one `translate_a/t` request per string group.
PA_URL = "https://translate-pa.googleapis.com/v1/translateHtml"
PA_KEY = "AIzaSyATBXajvzQLTDHEQbcpq0Ihe0vWDHmO520"

PLACEHOLDER = re.compile(r"\{\d+\}")


def dart_unescape(value: str) -> str:
    out: list[str] = []
    i = 0
    while i < len(value):
        ch = value[i]
        if ch == "\\" and i + 1 < len(value):
            nxt = value[i + 1]
            mapping = {
                "n": "\n",
                "r": "\r",
                "t": "\t",
                "'": "'",
                '"': '"',
                "\\": "\\",
                "$": "$",
            }
            out.append(mapping.get(nxt, nxt))
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def read_english() -> dict[str, str]:
    source = open(STRINGS, encoding="utf-8").read()
    start = source.index("const Map<String, String> _en = <String, String>{")
    end = source.index("\n};", start)
    block = source[start:end]
    pattern = re.compile(
        r"^\s*'((?:[^'\\]|\\.)*)':\s*'((?:[^'\\]|\\.)*)',\s*$"
    )
    result: dict[str, str] = {}
    for line in block.splitlines():
        match = pattern.match(line)
        if match:
            result[dart_unescape(match.group(1))] = dart_unescape(match.group(2))
    return result


def _html_escape(text: str) -> str:
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
        .replace("'", "&#39;")
    )


def _translate_pa(texts: list[str], target: str) -> list[str]:
    payload = json.dumps(
        [[[_html_escape(t) for t in texts], "en", target], "wt_lib"]
    )
    request = urllib.request.Request(
        PA_URL,
        data=payload.encode("utf-8"),
        headers={
            "Content-Type": "application/json+protobuf",
            "X-Goog-API-Key": PA_KEY,
            "User-Agent": "Mozilla/5.0 (ODM translation generator)",
        },
    )
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        decoded = json.loads(response.read().decode("utf-8"))
    # Response shape: [["translated", "one", "per", "input"]]
    if (
        isinstance(decoded, list)
        and len(decoded) == 1
        and isinstance(decoded[0], list)
        and len(decoded[0]) == len(texts)
    ):
        return [html.unescape(str(item)) for item in decoded[0]]
    raise ValueError(f"unexpected translateHtml shape len={len(decoded) if isinstance(decoded, list) else '?'}")


def _translate_legacy(texts: list[str], target: str) -> list[str]:
    params = [("client", "gtx"), ("sl", "en"), ("tl", target)]
    params += [("q", text) for text in texts]
    url = "https://translate.googleapis.com/translate_a/t?" + urllib.parse.urlencode(params)
    request = urllib.request.Request(
        url, headers={"User-Agent": "Mozilla/5.0 (ODM translation generator)"}
    )
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        payload = json.loads(response.read().decode("utf-8"))
    if isinstance(payload, str):
        payload = [payload]
    if isinstance(payload, list) and len(payload) == len(texts):
        return [str(item) for item in payload]
    raise ValueError("unexpected translate_a/t shape")


def translate_batch(texts: list[str], target: str) -> tuple[list[str], bool]:
    delay = 3.0
    for attempt in range(RETRIES):
        for provider in (_translate_pa, _translate_legacy):
            try:
                return provider(texts, target), False
            except Exception:  # noqa: BLE001 - try the next provider, then retry
                continue
        if attempt < RETRIES - 1:
            time.sleep(delay)
            delay = min(delay * 2, 45.0)
    print(
        f"    ! batch failed for {target}; keeping English for {len(texts)} strings",
        flush=True,
    )
    return list(texts), True


def translate_language(code: str, english: dict[str, str]) -> dict[str, str]:
    target = TARGETS.get(code, code)
    keys = list(english.keys())
    values = [english[key] for key in keys]
    translated: list[str] = []
    failed_batches = 0
    for start in range(0, len(values), BATCH):
        chunk = values[start:start + BATCH]
        chunk_out, failed = translate_batch(chunk, target)
        translated.extend(chunk_out)
        failed_batches += int(failed)
        time.sleep(SLEEP)
    result: dict[str, str] = {}
    lost = 0
    identical = 0
    for key, source_text, text in zip(keys, values, translated):
        text = text.strip()
        # Never drop placeholders: fall back to English for that entry.
        if PLACEHOLDER.findall(source_text) != PLACEHOLDER.findall(text) or not text:
            text = source_text
            lost += 1
        if text == source_text and len(source_text) > 3:
            identical += 1
        result[key] = text
    if lost or failed_batches or identical > len(values) * 0.4:
        print(
            f"    {code}: {identical}/{len(values)} identical, "
            f"{lost} kept for placeholders, {failed_batches} failed batches",
            flush=True,
        )
    return result


def sync_language(code: str, english: dict[str, str]) -> None:
    """Keep existing translations, translate only newly added English keys."""
    path = os.path.join(OUT_DIR, f"{code}.json")
    existing: dict[str, str] = {}
    if os.path.exists(path):
        with open(path, encoding="utf-8") as handle:
            existing = json.load(handle)
    missing_keys = [key for key in english if key not in existing]
    translated: dict[str, str] = {}
    if missing_keys:
        target = TARGETS.get(code, code)
        values = [english[key] for key in missing_keys]
        out, failed = translate_batch(values, target)
        for key, source_text, text in zip(missing_keys, values, out):
            text = text.strip()
            if PLACEHOLDER.findall(source_text) != PLACEHOLDER.findall(text) or not text:
                text = source_text
            translated[key] = text
    result = {
        key: existing.get(key) or translated.get(key) or english[key]
        for key in english
    }
    write_language(code, result)
    added = len(missing_keys)
    print(f"  sync {code} (+{added})", flush=True)


def write_language(code: str, data: dict[str, str]) -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, f"{code}.json")
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(data, handle, ensure_ascii=False, separators=(",", ":"))
        handle.write("\n")


def check(english: dict[str, str]) -> int:
    missing_files = []
    mismatched = []
    for code in LANGUAGES:
        if code in ("ar", "en", "en_GB"):
            continue
        path = os.path.join(OUT_DIR, f"{code}.json")
        if not os.path.exists(path):
            missing_files.append(code)
            continue
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        if set(data) != set(english):
            mismatched.append((code, len(english) - len(set(data) & set(english))))
    if missing_files:
        print(f"missing files ({len(missing_files)}): {', '.join(missing_files)}")
    if mismatched:
        for code, missing in mismatched:
            print(f"key mismatch: {code} missing {missing}")
    if not missing_files and not mismatched:
        print(f"OK: {len(LANGUAGES) - 3} translation files match the {len(english)} English keys")
        return 0
    return 1


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--only", help="comma-separated language codes")
    parser.add_argument("--check", action="store_true", help="verify key parity only")
    parser.add_argument(
        "--force", action="store_true", help="regenerate files that already exist"
    )
    parser.add_argument(
        "--workers", type=int, default=WORKERS, help="parallel languages"
    )
    parser.add_argument(
        "--sync",
        action="store_true",
        help="keep existing translations, translate only missing keys",
    )
    args = parser.parse_args()

    english = read_english()
    if not english:
        print("could not parse the English map", file=sys.stderr)
        return 2
    if args.check:
        return check(english)

    wanted = LANGUAGES
    if args.only:
        wanted = [code.strip() for code in args.only.split(",") if code.strip()]
        unknown = [code for code in wanted if code not in LANGUAGES]
        if unknown:
            print(f"unknown language codes: {', '.join(unknown)}", file=sys.stderr)
            return 2

    todo = [
        code
        for code in wanted
        if code not in ("ar", "en", "en_GB")
        and (
            args.sync
            or args.force
            or not os.path.exists(os.path.join(OUT_DIR, f"{code}.json"))
        )
    ]
    print(
        f"source: {len(english)} English keys -> {len(todo)} languages "
        f"({len(wanted)} requested, {args.workers} workers"
        f"{', sync' if args.sync else ''})",
        flush=True,
    )
    if not todo:
        return check(english)

    failures: list[str] = []

    def work(code: str) -> None:
        try:
            if args.sync:
                sync_language(code, english)
            else:
                data = translate_language(code, english)
                write_language(code, data)
                print(f"  done {code}", flush=True)
        except Exception as error:  # noqa: BLE001 - one language must not stop the rest
            failures.append(code)
            print(f"  FAILED {code}: {error}", flush=True)

    with ThreadPoolExecutor(max_workers=max(1, args.workers)) as pool:
        list(pool.map(work, todo))

    if failures:
        print(f"failed languages: {', '.join(failures)}", flush=True)
        return 1
    return check(english)


if __name__ == "__main__":
    raise SystemExit(main())
