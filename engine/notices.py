#!/usr/bin/env python3
"""Write THIRD-PARTY-NOTICES.txt: the licence texts of every crate built into the app."""
import json
import pathlib
import re
import subprocess

here = pathlib.Path(__file__).resolve().parent
crates = {}
for target in ("aarch64-apple-darwin", "aarch64-apple-ios"):
    meta = json.loads(subprocess.check_output(
        ["cargo", "metadata", "--locked", "--format-version", "1", "--filter-platform", target], cwd=here))
    packages = {p["id"]: p for p in meta["packages"]}
    nodes = {n["id"]: n for n in meta["resolve"]["nodes"]}
    todo, seen = [meta["resolve"]["root"]], set()
    while todo:
        crate = todo.pop()
        if crate in seen:
            continue
        seen.add(crate)
        # Build scripts, procedural macros and test helpers do not end up in the app.
        if any("proc-macro" in t["kind"] for t in packages[crate]["targets"]):
            continue
        if packages[crate]["source"]:
            crates[crate] = packages[crate]
        todo += [d["pkg"] for d in nodes[crate]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]

texts, bare = {}, []
for p in sorted(crates.values(), key=lambda p: (p["name"], p["version"])):
    name = f'{p["name"]} {p["version"]} ({p["license"] or "see text"})'
    folder = pathlib.Path(p["manifest_path"]).parent
    files = [f for f in sorted(folder.iterdir())
             if f.is_file() and re.match(r"(?i)(licen[cs]e|copying|notice|unlicense|copyright)", f.name)]
    if not files:
        bare.append(f'{name}  {p["repository"] or ""}'.rstrip())
    for f in files:
        text = f.read_text(errors="replace").strip()
        texts.setdefault(re.sub(r"\s+", " ", text), (text, []))[1].append(name)

rule = "\n\n" + "=" * 78 + "\n\n"
out = ["TinyStream includes Outpace (GNU AGPL, version 3 or later; see LICENSE), the Rust standard\n"
       "library (MIT or Apache 2.0, https://www.rust-lang.org) and the open-source components below."]
if bare:
    out.append("These name their licence but include no licence file:\n\n" + "\n".join(bare))
for text, names in sorted(texts.values(), key=lambda t: t[1][0]):
    out.append("\n".join(dict.fromkeys(names)) + "\n\n" + text)
(here.parent / "THIRD-PARTY-NOTICES.txt").write_text(rule.join(out) + "\n")
print(len(crates), "crates,", len(texts), "texts,", len(bare), "without a file")
