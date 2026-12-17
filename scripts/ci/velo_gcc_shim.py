#!/usr/bin/env python3
"""GCC invocation shim for building the pinned Velo compiler on Linux.

Upstream bug (easylang std/path/path.vl `path_to_native`): the Velo
driver converts every '/' in compiler-command paths to '\\'
unconditionally, so on Linux gcc receives e.g.
`.velo_cache\\main_<hash>.c` and fails with "No such file or
directory". This shim sits first on PATH under the names gcc/cc/
x86_64-*-gcc, rewrites backslashes to forward slashes in argv, and
execs the real compiler. It also intercepts the determinism
check's internal `bin\\velo_gen2.exe` executions (quoted, so dash
looks up the literal backslash name, or unquoted, collapsing to
`binvelo_gen2.exe`) and execs the real Gen2/Gen3 binaries via
VELO_GEN2_ABS / VELO_GEN3_ABS. Remove when upstream fixes
path_to_native to be platform-aware. See .github/workflows/ci.yml.
"""
import os
import sys

base = os.path.basename(sys.argv[0]).replace("\\", "")
if base.startswith("binvelo_gen2"):
    target = os.environ["VELO_GEN2_ABS"]
    os.execv(target, [target] + sys.argv[1:])
if base.startswith("binvelo_gen3"):
    target = os.environ["VELO_GEN3_ABS"]
    os.execv(target, [target] + sys.argv[1:])

suffix = base.rsplit("-", 1)[-1]
candidates = [
    "/usr/bin/" + base,
    "/usr/bin/x86_64-linux-gnu-" + suffix,
    "/usr/bin/gcc",
    "/usr/bin/cc",
    "/usr/bin/x86_64-linux-gnu-gcc",
]
real = "/usr/bin/gcc"
for cand in candidates:
    if os.path.exists(cand):
        real = cand
        break
args = [a.replace("\\", "/") for a in sys.argv[1:]]
os.execv(real, [real] + args)
