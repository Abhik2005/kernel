import os, subprocess, sys

env = dict(os.environ)
env["PATH"] = r"C:\msys64\ucrt64\bin;" + env.get("PATH", "")
GCC = "x86_64-elf-gcc"
variants = ["fix64"]

for v in variants:
    src = f"build/variants/boot_{v}.S"
    obj = f"build/variants/boot_{v}.o"
    elf = f"build/variants/kernel_{v}.elf"
    log = f"build/variants/serial_{v}.log"
    a = subprocess.run([GCC, "-c", src, "-o", obj], env=env, capture_output=True, text=True)
    if a.returncode != 0:
        print(v, "ASSEMBLE FAIL", a.stderr.strip()[:300]); continue
    l = subprocess.run([GCC, "-nostdlib", "-T", "linker.ld", obj, "build/panic.o",
                        "build/kmain_elf.o", "-o", elf], env=env, capture_output=True, text=True)
    if l.returncode != 0:
        print(v, "LINK FAIL", l.stderr.strip()[:300]); continue
    p = subprocess.Popen(["qemu-system-x86_64", "-kernel", elf, "-serial", f"file:{log}",
                          "-display", "none", "-no-reboot", "-m", "64"],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        rc = p.wait(timeout=12); status = f"exited rc={rc}"
    except subprocess.TimeoutExpired:
        p.kill(); p.wait(timeout=10); status = "timeout (still running)"
    data = open(log, "rb").read() if os.path.exists(log) else b""
    print(f"{v}: {status} serial={data[:240]!r} hello={b'Hello from Velo' in data} banner={b'M2' in data}")
