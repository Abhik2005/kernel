import subprocess, time

qemu = subprocess.Popen(
    ["qemu-system-x86_64", "-kernel", "build/variants/kernel_4k.elf",
     "-display", "none", "-m", "64", "-s", "-S"],
    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(2)
gdb_cmds = [
    "set architecture i386:x86-64",
    "target remote :1234",
    "info registers",
    "break *0x1000b4",
    "continue",
    "info registers",
    "x/4gx 0x101000",   # PML4[0..3] pa=va (unpaged)
    "x/4gx 0x102000",   # PDPT
    "x/4gx 0x103000",   # PD
    "x/2gx 0x104000",   # PT[0..1]
    "x/1gx 0x104800",   # PT[256] (0x100000 page)
    "detach",
]
args = ["gdb", "-batch"]
for c in gdb_cmds:
    args += ["-ex", c]
args.append("build/variants/kernel_4k.elf")
try:
    r = subprocess.run(args, capture_output=True, text=True, timeout=60)
    print(r.stdout)
    print("STDERR:", r.stderr[:2000])
finally:
    qemu.kill()
    qemu.wait(timeout=10)
