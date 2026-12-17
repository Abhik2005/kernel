import subprocess, time

env_path = r"C:\msys64\ucrt64\bin;"
nm = subprocess.run(["x86_64-elf-nm", "build/kernel.elf"], capture_output=True, text=True,
                    env={"PATH": env_path + __import__("os").environ.get("PATH", "")})
syms = {}
for line in nm.stdout.splitlines():
    parts = line.split()
    if len(parts) >= 3:
        try:
            syms[parts[2]] = int(parts[0], 16)
        except ValueError:
            pass
print({k: hex(v) for k, v in syms.items() if k in ("gdt_table", "load_gdt", "cpu_install", "tss_struct")})
gdt = syms["gdt_table"]
load_gdt = syms["load_gdt"]
# find segment reload: break at load_gdt return is hard; use cpu_install+offset search via objdump in shell beforehand.
# We break at load_gdt entry (dump gdtr), then step over lgdt and continue to a second break set by address passed in argv.
import sys
bp2 = sys.argv[1] if len(sys.argv) > 1 else "0x100b85"

qemu = subprocess.Popen(["qemu-system-x86_64", "-kernel", "build/kernel.elf",
                         "-display", "none", "-m", "128", "-s", "-S"],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(2)
cmds = [
    "set architecture i386:x86-64",
    "target remote :1234",
    "info registers",
    f"break *{bp2}",
    "continue",
    f"x/64xb {gdt:#x}",
    "detach",
]
args = ["gdb", "-batch"]
for c in cmds:
    args += ["-ex", c]
try:
    r = subprocess.run(args, capture_output=True, text=True, timeout=90)
    out = r.stdout
    # print from first breakpoint onwards, trimmed
    idx = out.find("Breakpoint 1,")
    print(out[idx:idx+4000] if idx >= 0 else out[-4000:])
    print("STDERR tail:", r.stderr[-500:])
finally:
    qemu.kill(); qemu.wait(timeout=10)
