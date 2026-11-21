#!/usr/bin/env python3
"""Compiles the Slang shaders in Shaders/ for the engine's two GPU backends: Metal Shading Language
(--metal) and SPIR-V for Vulkan (--spirv). The CMake build runs it; generated files live in the
build folder, not in git.

Metal (--metal OUTDIR): each entry point is compiled on its own (so it only takes the resources it
uses, at the registers the Slang source declares) and wrapped in a namespace named after it; the
results for one .slang file are merged into OUTDIR/<Name>.metal, which the app compiles at startup.
Entry points are then found as "<entry>::<entry>".

Register numbers in the Slang source are the Metal binding slots: b/t (buffers) -> [[buffer(N)]],
t (read textures) and u (writable textures) -> [[texture(N)]], s -> [[sampler(N)]]. Slang ignores
the number of a writable texture's u register on Metal, so this script sets those slots itself,
then checks every slot of every entry point against the declarations.

SPIR-V (--spirv OUTDIR): each entry point becomes OUTDIR/<Name>/<entry>.spv, and OUTDIR/<Name>.layout
lists every resource each entry point uses. Vulkan has one binding space per descriptor set where
Metal has one slot space per stage and resource kind, so the Metal slot is turned into a binding:

    binding = stage base (vertex and compute 0, fragment 128)
            + kind base (buffers 0, textures 32, samplers 64)
            + Metal slot

and every resource goes in descriptor set 0. Buffers use scalar layout (the device enables
scalarBlockLayout), so structs pack like the C++ ones and like Metal (float3 takes 12 bytes). The renderer keeps binding by Metal slot, and the
Vulkan backend computes the same number. The script rewrites the Binding and DescriptorSet
decorations in the SPIR-V itself, so the Slang sources need no Vulkan annotations.

Usage: python3 Scripts/build_shaders.py (--metal OUTDIR | --spirv OUTDIR) [Name ...]
       (default: every Shaders/*.slang)
Slang: $SLANGC, else .tools/slang-*/bin/slangc, else the Vulkan SDK's ($VULKAN_SDK/bin or Bin),
else slangc on PATH.
"""
import glob
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHADERS = os.path.join(ROOT, "Shaders")
# Silenced warnings: registers without Vulkan bindings (Vulkan comes later), and registers shared
# between entry points that never run together (Metal has a separate slot space per stage).
DISABLED_WARNINGS = "39029,39001,39013"


def find_slangc():
    if os.environ.get("SLANGC"):
        return os.environ["SLANGC"]
    exe = "slangc.exe" if os.name == "nt" else "slangc"
    tools = sorted(glob.glob(os.path.join(ROOT, ".tools", "slang-*", "bin", exe)))
    if tools:
        return tools[-1]
    sdk = os.environ.get("VULKAN_SDK")
    if sdk:
        for sub in ("bin", "Bin"):
            path = os.path.join(sdk, sub, exe)
            if os.path.exists(path):
                return path
    found = shutil.which("slangc")
    if not found:
        sys.exit("slangc not found: set SLANGC, install the Vulkan SDK (it includes Slang), "
                 "or unpack a Slang release into .tools/")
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
    text = open(path, encoding="utf-8").read()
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


# --- SPIR-V -------------------------------------------------------------------------------------

STAGE_BASE = {"compute": 0, "vertex": 0, "fragment": 128}
KIND_BASE = {"buffer": 0, "texture": 32, "sampler": 64}
STAGE_NAMES = {"compute": "compute", "vertex": "vertex", "fragment": "fragment"}


def metal_kind_and_slot(decl):
    """(Metal kind, slot, Vulkan descriptor type) of a declaration."""
    type_name, cls, num = decl
    if cls == "s":
        return "sampler", num, "sampler"
    if type_name.startswith("ConstantBuffer"):
        return "buffer", num, "uniform"
    if type_name.startswith("RWStructuredBuffer"):
        return "buffer", num, "rw-storage"
    if "StructuredBuffer" in type_name:
        return "buffer", num, "storage"
    if type_name.startswith("WTexture") or type_name.startswith("RWTexture"):
        return "texture", num, "storage-image"
    if type_name.startswith("Texture"):
        return "texture", num, "sampled-image"
    sys.exit(f"don't know the Vulkan descriptor type of '{type_name}'")


def patch_spirv(path, entry, stage, decls):
    """Sets every resource's DescriptorSet to 0 and its Binding from its Metal slot; returns the
    resources as (binding, descriptor type, Metal kind, slot, name)."""
    data = open(path, "rb").read()
    words = list(struct.unpack(f"<{len(data) // 4}I", data))
    names, i = {}, 5
    while i < len(words):                    # OpName: id → name
        count, op = words[i] >> 16, words[i] & 0xFFFF
        if op == 5:
            raw = struct.pack(f"<{count - 2}I", *words[i + 2:i + count])
            names[words[i + 1]] = raw.split(b"\0", 1)[0].decode()
        i += count
    resources, i = {}, 5
    while i < len(words):                    # OpDecorate id Binding/DescriptorSet value
        count, op = words[i] >> 16, words[i] & 0xFFFF
        if op == 71 and count == 4 and words[i + 2] in (33, 34):
            target = words[i + 1]
            name = names.get(target)
            if name not in decls:
                sys.exit(f"{entry}: SPIR-V resource '{name}' has no register declaration")
            kind, slot, dtype = metal_kind_and_slot(decls[name])
            binding = STAGE_BASE[stage] + KIND_BASE[kind] + slot
            words[i + 3] = binding if words[i + 2] == 33 else 0
            resources[target] = (binding, dtype, kind, slot, name)
        i += count
    open(path, "wb").write(struct.pack(f"<{len(words)}I", *words))
    used = sorted(resources.values())
    for a, b in zip(used, used[1:]):
        if a[0] == b[0]:
            sys.exit(f"{entry}: '{a[4]}' and '{b[4]}' would share binding {a[0]}")
    return used


def build_spirv(name, slangc, out_dir):
    src = os.path.join(SHADERS, name + ".slang")
    text = open(src, encoding="utf-8").read()
    entries = [(m.group(2), m.group(1)) for m in ENTRY_RE.finditer(text)]
    if not entries:
        sys.exit(f"{src}: no entry points")
    decls = declarations(source_with_includes(src))
    os.makedirs(os.path.join(out_dir, name), exist_ok=True)
    lines = [f"# Generated from Shaders/{name}.slang by Scripts/build_shaders.py --spirv.",
             "# entry stage binding descriptor-type metal-kind metal-slot name"]
    for entry, stage in entries:
        out = os.path.join(out_dir, name, entry + ".spv")
        cmd = [slangc, src, "-target", "spirv", "-entry", entry, "-o", out, "-I", SHADERS,
               "-fvk-use-entrypoint-name", "-fvk-use-scalar-layout", "-warnings-disable", DISABLED_WARNINGS]
        result = subprocess.run(cmd, capture_output=True, text=True)
        if result.returncode != 0 or not os.path.exists(out):
            sys.exit(f"slangc (SPIR-V) failed for {name}.{entry}:\n{result.stderr}")
        if result.stderr.strip():
            print(result.stderr.strip())
        for binding, dtype, kind, slot, res in patch_spirv(out, entry, stage, decls):
            lines.append(f"{entry} {STAGE_NAMES[stage]} {binding} {dtype} {kind} {slot} {res}")
        if not any(l.startswith(entry + " ") for l in lines):
            lines.append(f"{entry} {STAGE_NAMES[stage]} - - - - -")   # no resources
    layout = os.path.join(out_dir, name + ".layout")
    content = "\n".join(lines) + "\n"
    if not os.path.exists(layout) or open(layout, encoding="utf-8").read() != content:
        open(layout, "w", encoding="utf-8", newline="\n").write(content)
    print(f"{name}: {len(entries)} SPIR-V entry points")


# --- Metal -------------------------------------------------------------------------------------

def build(name, slangc, out_dir):
    src = os.path.join(SHADERS, name + ".slang")
    text = open(src, encoding="utf-8").read()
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
            msl = fix_and_check(open(out, encoding="utf-8").read(), entry, decls)
            body = "\n".join(l for l in msl.split("\n")
                             if not l.startswith("#include") and l.strip() != "using namespace metal;")
            parts.append(f"namespace {entry} {{\n{body.strip()}\n}} // namespace {entry}\n")
    header = (f"// Generated from Shaders/{name}.slang by Scripts/build_shaders.py. Do not edit:\n"
              f"// change the .slang file and run the script again.\n"
              "#include <metal_stdlib>\n#include <metal_math>\n#include <metal_texture>\n"
              "using namespace metal;\n\n")
    result = header + "\n".join(parts)
    os.makedirs(out_dir, exist_ok=True)
    dest = os.path.join(out_dir, name + ".metal")
    if not os.path.exists(dest) or open(dest, encoding="utf-8").read() != result:
        open(dest, "w", encoding="utf-8", newline="\n").write(result)
        print(f"wrote {dest} ({len(entries)} entry points)")
    else:
        print(f"{name}: up to date")


def main():
    slangc = find_slangc()
    args = sys.argv[1:]
    if args[:1] not in (["--metal"], ["--spirv"]) or len(args) < 2:
        sys.exit("usage: build_shaders.py (--metal OUTDIR | --spirv OUTDIR) [Name ...]")
    mode, out_dir, args = args[0], os.path.abspath(args[1]), args[2:]
    names = args or sorted(os.path.splitext(os.path.basename(p))[0]
                                   for p in glob.glob(os.path.join(SHADERS, "*.slang"))
                                   if not os.path.basename(p).startswith("_"))
    for name in names:
        if mode == "--spirv":
            build_spirv(name, slangc, out_dir)
        else:
            build(name, slangc, out_dir)


if __name__ == "__main__":
    main()
