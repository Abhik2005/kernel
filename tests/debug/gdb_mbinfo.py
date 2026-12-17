import subprocess, time, os

env = dict(os.environ)
env["PATH"] = r"C:\msys64\ucrt64\bin;" + env.get("PATH", "")
nm = subprocess.run(["x86_64-elf-nm", "build/kernel.elf"], capture_output=True, text=True, env=env)
syms = {}
for line in nm.stdout.splitlines():
    p = line.split()
    if len(p) >= 3:
        try:
            syms[p[2]] = int(p[0], 16)
        except ValueError:
            pass
kmain = syms["kmain"]
print("kmain=", hex(kmain))

qemu = subprocess.Popen(["qemu-system-x86_64", "-kernel", "build/kernel.elf",
                         "-display", "none", "-m", "128", "-s", "-S"],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(2)
cmds = [
    "set architecture i386:x86-64",
    "target remote :1234",
    "info registers",
    f"break *{kmain:#x}",
    "continue",
    "info registers",
    "x/16wx 0x1580",
    "x/16gx 0x1580",
    "x/42wx 0x15c8",
    "detach",
]
args = ["gdb", "-batch"]
for c in cmds:
    args += ["-ex", c]
try:
    r = subprocess.run(args, capture_output=True, text=True, timeout=90)
    out = r.stdout
    idx = out.find(f"Breakpoint 1,")
    # second info registers block starts after breakpoint line; print from breakpoint
    print(out[idx:idx+6000] if idx >= 0 else out[-6000:])
finally:
    qemu.kill(); qemu.wait(timeout=10)
