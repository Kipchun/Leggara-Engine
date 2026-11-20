#!/usr/bin/env python3
"""Compiles the Slang shaders in Shaders/ to Metal Shading Language for the Swift app.

Each entry point is compiled on its own (so it only takes the resources it uses, at the
registers the Slang source declares) and wrapped in a namespace named after it; the results for
one .slang file are merged into Sources/LeggaraEngine/<Name>.metal, which the app compiles at
startup as before. Entry points are then found as "<entry>::<entry>".

Register numbers in the Slang source are the Metal binding slots: b/t (buffers) -> [[buffer(N)]],
t (read textures) and u (writable textures) -> [[texture(N)]], s -> [[sampler(N)]]. Slang ignores
the number of a writable texture's u register on Metal, so this script sets those slots itself,
then checks every slot of every entry point against the declarations.

Usage: python3 Scripts/build_shaders.py [Name ...]    (default: every Shaders/*.slang)
Slang: $SLANGC, else .tools/slang-*/bin/slangc, else slangc on PATH.
"""
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHADERS = os.path.join(ROOT, "Shaders")
OUT_DIR = os.path.join(ROOT, "Sources", "LeggaraEngine")
# Silenced warnings: registers without Vulkan bindings (Vulkan comes later), and registers shared
# between entry points that never run together (Metal has a separate slot space per stage).
DISABLED_WARNINGS = "39029,39001,39013"


def find_slangc():
    if os.environ.get("SLANGC"):
        return os.environ["SLANGC"]
    tools = sorted(glob.glob(os.path.join(ROOT, ".tools", "slang-*", "bin", "slangc")))
    if tools:
        return tools[-1]
    found = shutil.which("slangc")
    if not found:
        sys.exit("slangc not found: set SLANGC, or unpack a Slang release into .tools/")
    return found


ENTRY_RE = re.compile(r'\[shader\("(compute|vertex|fragment)"\)\]\s*(?:(?:\[[^\]]*\]|//[^\n]*)\s*)*[\w<>]+\s+(\w+)\s*\(')
DECL_RE = re.compile(r'^\s*(?:static\s+)?([A-Za-z_][\w<>, ]*?)\s+(\w+)\s*(?:\[[^\]]*\])?\s*:\s*register\(([btsu])(\d+)\)', re.M)
PARAM_RE = re.compile(r'(\w+?)(?:_\d+)?\s*\[\[(buffer|texture|sampler)\((\d+)\)\]\]')


def source_with_includes(path, seen=None):
    """The .slang file with its #include files, for finding declarations."""
    seen = seen or set()
    if path in seen:
        return ""
    seen.add(path)
    text = open(path).read()
    for inc in re.findall(r'#include\s+"([^"]+)"', text):
        text += "\n" + source_with_includes(os.path.join(os.path.dirname(path), inc), seen)
    return text


def declarations(text):
    """name -> (type, register class, number)."""
    decls = {}
    for m in DECL_RE.finditer(text):
        decls[m.group(2)] = (m.group(1).strip(), m.group(3), int(m.group(4)))
    return decls


def expected_slot(kind, decl):
    _, cls, num = decl
    if kind == "sampler":
        return num if cls == "s" else None
    if kind == "texture":
        return num if cls in "tu" else None
    return num if cls in "btu" else None   # buffer


def fix_and_check(msl, entry, decls):
    lines = msl.split("\n")
    sig = next(i for i, l in enumerate(lines) if re.match(r'\[\[(kernel|vertex|fragment)\]\]', l))
    used = {}

    def fix(m):
        name, kind, slot = m.group(1), m.group(2), int(m.group(3))
        if name not in decls:
            sys.exit(f"{entry}: parameter '{name}' [[{kind}({slot})]] has no register declaration")
        want = expected_slot(kind, decls[name])
        if want is None:
            sys.exit(f"{entry}: '{name}' is a {kind} but is declared with register {decls[name][1]}")
        if want != slot and not (kind == "texture" and decls[name][1] == "u"):
            sys.exit(f"{entry}: '{name}' came out at {kind}({slot}), declared {decls[name][1]}{want}")
        key = (kind, want)
        if key in used and used[key] != name:
            sys.exit(f"{entry}: {kind}({want}) is used by both '{used[key]}' and '{name}'")
        used[key] = name
        return m.group(0).replace(f"[[{kind}({slot})]]", f"[[{kind}({want})]]")

    lines[sig] = PARAM_RE.sub(fix, lines[sig])
    return "\n".join(lines)


def build(name, slangc):
    src = os.path.join(SHADERS, name + ".slang")
    text = open(src).read()
    entries = [m.group(2) for m in ENTRY_RE.finditer(text)]
    if not entries:
        sys.exit(f"{src}: no entry points")
    decls = declarations(source_with_includes(src))
    parts = []
    with tempfile.TemporaryDirectory() as tmp:
        for entry in entries:
            out = os.path.join(tmp, entry + ".metal")
            cmd = [slangc, src, "-target", "metal", "-entry", entry, "-o", out, "-I", SHADERS,
                   "-line-directive-mode", "none", "-warnings-disable", DISABLED_WARNINGS]
            result = subprocess.run(cmd, capture_output=True, text=True)
            if result.returncode != 0 or not os.path.exists(out):
                sys.exit(f"slangc failed for {name}.{entry}:\n{result.stderr}")
            if result.stderr.strip():
                print(result.stderr.strip())
            msl = fix_and_check(open(out).read(), entry, decls)
            body = "\n".join(l for l in msl.split("\n")
                             if not l.startswith("#include") and l.strip() != "using namespace metal;")
            parts.append(f"namespace {entry} {{\n{body.strip()}\n}} // namespace {entry}\n")
    header = (f"// Generated from Shaders/{name}.slang by Scripts/build_shaders.py. Do not edit:\n"
              f"// change the .slang file and run the script again.\n"
              "#include <metal_stdlib>\n#include <metal_math>\n#include <metal_texture>\n"
              "using namespace metal;\n\n")
    result = header + "\n".join(parts)
    dest = os.path.join(OUT_DIR, name + ".metal")
    if not os.path.exists(dest) or open(dest).read() != result:
        open(dest, "w").write(result)
        print(f"wrote {os.path.relpath(dest, ROOT)} ({len(entries)} entry points)")
    else:
        print(f"{name}: up to date")


def main():
    slangc = find_slangc()
    names = sys.argv[1:] or sorted(os.path.splitext(os.path.basename(p))[0]
                                   for p in glob.glob(os.path.join(SHADERS, "*.slang"))
                                   if not os.path.basename(p).startswith("_"))
    for name in names:
        build(name, slangc)


if __name__ == "__main__":
    main()
