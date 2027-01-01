#!/usr/bin/env python3
"""Writes the third-party notices that ship with the packaged apps.

    python3 scripts/third_party_notices.py            # rewrite the notices
    python3 scripts/third_party_notices.py --check    # fail if they are stale (CI)
    python3 scripts/third_party_notices.py --android-deps FILE
        # fail if `gradlew :app:dependencies` output names a group with no entry

What goes in each file is set in scripts/third-party-notices.json. Rust crates
come from `cargo metadata --locked`; their licence texts are read from the
downloaded crate sources. Standard texts for crates that ship none are in
scripts/license-texts/.
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HERE = os.path.dirname(os.path.abspath(__file__))  # scripts/ or Scripts/
TEXTS = os.path.join(HERE, "license-texts")
NAMED = re.compile(r"^(licen[cs]e|copying|copyright|notice|unlicense|ofl|ufl)|license\.txt$", re.I)
SKIP_DIRS = {"target", "tests", "test", "benches", "examples"}
STANDARD = ["MIT", "Apache-2.0", "Zlib", "BSD-3-Clause", "BSL-1.0", "MPL-2.0"]
RULE = "=" * 78


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        lines = f.read().replace("\r\n", "\n").split("\n")
    return "\n".join(line.rstrip() for line in lines).strip("\n")


def crates(manifest, packages):
    meta = json.loads(subprocess.check_output([
        "cargo", "metadata", "--locked", "--all-features", "--format-version", "1",
        "--manifest-path", os.path.join(ROOT, manifest)]))
    pkgs = {p["id"]: p for p in meta["packages"]}
    nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
    todo = [i for i in meta["workspace_members"] if not packages or pkgs[i]["name"] in packages]
    seen = set()
    while todo:
        i = todo.pop()
        if i in seen:
            continue
        seen.add(i)
        # Normal dependencies only: dev and build dependencies are not shipped.
        todo += [d["pkg"] for d in nodes[i]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]
    return [pkgs[i] for i in seen if pkgs[i]["source"]]


def license_files(directory):
    found = []
    for root, dirs, files in os.walk(directory):
        rel = os.path.relpath(root, directory)
        depth = 0 if rel == "." else rel.count(os.sep) + 1
        dirs[:] = [] if depth >= 3 else sorted(d for d in dirs if d not in SKIP_DIRS)
        for name in sorted(files):
            if name.endswith((".rs", ".ttf", ".otf")) or "gpl" in name.lower():
                continue
            if NAMED.search(name) or (os.path.basename(root) == "fonts" and name.endswith(".txt")):
                found.append(os.path.relpath(os.path.join(root, name), directory).replace(os.sep, "/"))
    return sorted(found)


def standard_ids(expression, who):
    """One standard text for each AND term of an SPDX expression."""
    chosen = []
    for term in re.split(r"\s+AND\s+", expression or ""):
        options = re.findall(r"[A-Za-z0-9.\-]+", term)
        pick = next((s for s in STANDARD if s in options), None)
        if pick:
            chosen.append(pick)
    if not chosen:
        sys.exit(f"{who}: no licence file and no standard text for '{expression}'")
    return chosen


def render(title, output):
    components, texts = [], {}

    def add_text(text, who):
        texts.setdefault(text, []).append(who)

    found = {}
    for source in output.get("cargo", []):
        for p in crates(source["manifest"], source.get("packages")):
            found[(p["name"], p["version"])] = p
    for (name, version), p in sorted(found.items()):
        who = f"{name} {version}"
        directory = os.path.dirname(p["manifest_path"])
        files = license_files(directory)
        expression = p["license"] or "see the licence file"
        line = f"{who}  [{expression}]  https://crates.io/crates/{name}/{version}"
        for f in files:
            add_text(read(os.path.join(directory, f)), f"{who} ({f})")
        if not any("/" not in f for f in files):
            authors = ", ".join(p["authors"]) or f"the {name} authors"
            line += f"\n    Copyright (c) {authors}"
            for ident in standard_ids(p["license"], who):
                add_text(read(os.path.join(TEXTS, ident + ".txt")), who)
        components.append(line)

    for item in output.get("items", []):
        components.append(f"{item['name']}  [{item['license']}]")
        for f in item.get("files", []):
            add_text(read(os.path.join(ROOT, f)), item["name"])
        for ident in item.get("standard", []):
            add_text(read(os.path.join(TEXTS, ident + ".txt")), item["name"])

    for group, item in sorted(output.get("android", {}).items()):
        components.append(f"{item['name']} ({group})  [{item['license']}]")
        for f in item.get("files", []):
            add_text(read(os.path.join(ROOT, f)), item["name"])
        for ident in item.get("standard", []):
            add_text(read(os.path.join(TEXTS, ident + ".txt")), item["name"])

    out = [f"{title}: third-party notices", "",
           "This software includes the third-party work listed below. Each keeps its own",
           "license; the texts follow the list. The source of any component under the",
           "Mozilla Public License is available at the address shown beside it.", "",
           "Generated by scripts/third_party_notices.py. Do not edit by hand.", "",
           RULE, "Components", RULE, ""]
    out += components
    out += ["", RULE, "License texts", RULE]
    for text, users in sorted(texts.items(), key=lambda kv: (sorted(kv[1])[0], kv[0])):
        out += ["", "-" * 78, "Applies to: " + ", ".join(sorted(set(users))), "-" * 78, "", text]
    return "\n".join(out) + "\n"


def check_android(config, path):
    groups = [g for o in config["outputs"] for g in o.get("android", {})]
    found = set(re.findall(r"--- ([A-Za-z0-9_.\-]+):([A-Za-z0-9_.\-]+)", read(path)))
    if not found:
        sys.exit(f"{path}: no dependencies found; is it `gradlew :app:dependencies` output?")
    missing = sorted(f"{g}:{a}" for g, a in found
                     if not any(g == p or g.startswith(p + ".") for p in groups))
    if missing:
        sys.exit("No notices entry for:\n  " + "\n  ".join(missing)
                 + "\nAdd the group to scripts/third-party-notices.json and regenerate.")
    print(f"{len(found)} Android dependencies all have a notices entry")


def main(args):
    with open(os.path.join(HERE, "third-party-notices.json"), encoding="utf-8") as f:
        config = json.load(f)
    if args[:1] == ["--android-deps"]:
        return check_android(config, args[1])
    stale = []
    for output in config["outputs"]:
        text = render(config["title"], output)
        path = os.path.join(ROOT, output["path"])
        current = None
        if os.path.exists(path):
            with open(path, encoding="utf-8", newline="") as f:
                current = f.read().replace("\r\n", "\n")
        if current == text:
            continue
        if "--check" in args:
            stale.append(output["path"])
        else:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8", newline="\n") as f:
                f.write(text)
            print("wrote", output["path"])
    if stale:
        sys.exit("Stale notices: " + ", ".join(stale) + "\nRun python3 scripts/third_party_notices.py and commit.")


if __name__ == "__main__":
    main(sys.argv[1:])
