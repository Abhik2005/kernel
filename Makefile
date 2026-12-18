# Makefile — Velo kernel (MSYS2 bash / make; Windows PowerShell users:
# run the three commands in `all` manually, see ROADMAP §5.4).
# Windows/MSYS2: an unrelated binutils earlier on PATH makes the GCC
# drivers fail silently (exit 1, no output) — put UCRT64 first.
# Harmless on Linux (nonexistent dir is ignored).
PATH      := /c/msys64/usr/bin:/c/msys64/ucrt64/bin:$(PATH)
export PATH
# Windows/PowerShell-launched make otherwise cannot find sh.exe
# (it lives in /usr/bin, and make searches the startup PATH).
ifeq ($(OS),Windows_NT)
SHELL     := C:/msys64/usr/bin/sh.exe
endif
VELO      ?= /c/projects/easylang/bin/velo.exe
CROSS     ?= x86_64-elf-gcc
OBJCOPY   ?= objcopy
VELO_CFLAGS += -mcmodel=kernel -fno-pie -mno-red-zone -fstack-protector-strong -mstack-protector-guard=global -mstack-protector-guard-symbol=__stack_chk_guard -mno-sse -mno-mmx -mno-sse2 -mno-bmi -mno-bmi2
export VELO_CFLAGS
VELO_LDFLAGS += -no-pie -Wl,-z,noexecstack
export VELO_LDFLAGS

# build/ is gitignored, so fresh checkouts (and `make clean` trees)
# have no output directory; assembler rules write build/*.o first.
$(shell mkdir -p build)

KERNEL_VL := src/kmain.vl
ASM_OBJS  := build/boot.o build/isr.o build/cpu_data.o build/panic.o build/sched.o
VEL_SRCS  := $(wildcard src/*.vl src/drivers/*.vl src/arch/x86_64/*.vl src/mm/*.vl src/net/*.vl)

all: build/kernel.elf

build/kernel.elf: $(KERNEL_VL) $(VEL_SRCS) $(ASM_OBJS) build/ring3.o build/ap_trampoline.o linker.ld
	$(VELO) build $(KERNEL_VL) $(ASM_OBJS) build/ring3.o build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/boot.o: src/arch/x86_64/boot.S
	$(CROSS) -c $< -o $@

build/isr.o: src/arch/x86_64/isr.S
	$(CROSS) -c $< -o $@

build/ring3.o: src/arch/x86_64/ring3.S
	$(CROSS) -c $< -o $@

build/sched.o: src/arch/x86_64/sched.S
	$(CROSS) -c $< -o $@

build/ap_blob7k.elf: src/arch/x86_64/ap_blob.S
	$(CROSS) -nostdlib -static -no-pie -Ttext=0x7000 $< -o $@

build/ap_blob8k.elf: src/arch/x86_64/ap_blob.S
	$(CROSS) -nostdlib -static -no-pie -Ttext=0x8000 $< -o $@

build/ap_blob9k.elf: src/arch/x86_64/ap_blob.S
	$(CROSS) -nostdlib -static -no-pie -Ttext=0x9000 $< -o $@

build/ap_bloba.elf: src/arch/x86_64/ap_blob.S
	$(CROSS) -nostdlib -static -no-pie -Ttext=0xa000 $< -o $@

build/ap_blobb.elf: src/arch/x86_64/ap_blob.S
	$(CROSS) -nostdlib -static -no-pie -Ttext=0xb000 $< -o $@

build/ap_blobc.elf: src/arch/x86_64/ap_blob.S
	$(CROSS) -nostdlib -static -no-pie -Ttext=0xc000 $< -o $@

build/ap_blobd.elf: src/arch/x86_64/ap_blob.S
	$(CROSS) -nostdlib -static -no-pie -Ttext=0xd000 $< -o $@

build/ap_blob7k.bin: build/ap_blob7k.elf
	$(OBJCOPY) -O binary -j .text $< $@

build/ap_blob8k.bin: build/ap_blob8k.elf
	$(OBJCOPY) -O binary -j .text $< $@

build/ap_blob9k.bin: build/ap_blob9k.elf
	$(OBJCOPY) -O binary -j .text $< $@

build/ap_bloba.bin: build/ap_bloba.elf
	$(OBJCOPY) -O binary -j .text $< $@

build/ap_blobb.bin: build/ap_blobb.elf
	$(OBJCOPY) -O binary -j .text $< $@

build/ap_blobc.bin: build/ap_blobc.elf
	$(OBJCOPY) -O binary -j .text $< $@

build/ap_blobd.bin: build/ap_blobd.elf
	$(OBJCOPY) -O binary -j .text $< $@

build/ap_trampoline.o: src/arch/x86_64/ap_trampoline.S build/ap_blob7k.bin build/ap_blob8k.bin build/ap_blob9k.bin build/ap_bloba.bin build/ap_blobb.bin build/ap_blobc.bin build/ap_blobd.bin
	$(CROSS) -c $< -o $@

build/cpu_data.o: src/arch/x86_64/cpu_data.S
	$(CROSS) -c $< -o $@

build/panic.o: panic.c
	$(CROSS) -mcmodel=kernel -fno-pie -mno-bmi -mno-bmi2 -fstack-protector-strong -mstack-protector-guard=global -mstack-protector-guard-symbol=__stack_chk_guard -ffreestanding -nostdlib -c $< -o $@

# panic_test.vl is a standalone TU (own serial acts, no cpu.vl):
# link only boot.o+panic.o — isr.o would need isr_dispatch.
build/panic_test.elf: tests/panic_test.vl build/boot.o build/panic.o linker.ld
	$(VELO) build tests/panic_test.vl build/boot.o build/panic.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run: build/kernel.elf
	qemu-system-x86_64 -kernel build/kernel.elf -serial stdio -display none -no-reboot -m 128

run-panic-test: build/panic_test.elf
	qemu-system-x86_64 -kernel build/panic_test.elf -serial stdio -display none -no-reboot -m 128

build/pf_test.elf: tests/pf_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/pf_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-pf-test: build/pf_test.elf
	qemu-system-x86_64 -kernel build/pf_test.elf -serial stdio -display none -no-reboot -m 128

build/vmm_test.elf: tests/vmm_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/vmm_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-vmm-test: build/vmm_test.elf
	qemu-system-x86_64 -kernel build/vmm_test.elf -serial stdio -display none -no-reboot -m 128

build/heap_test.elf: tests/heap_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/heap_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-heap-test: build/heap_test.elf
	qemu-system-x86_64 -kernel build/heap_test.elf -serial stdio -display none -no-reboot -m 128

build/dev_test.elf: tests/dev_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/dev_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/ring3_test.elf: tests/ring3_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/ring3_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-ring3-test: build/ring3_test.elf
	qemu-system-x86_64 -kernel build/ring3_test.elf -serial stdio -display none -no-reboot -m 128

build/sched_test.elf: tests/sched_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/sched_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-sched-test: build/sched_test.elf
	qemu-system-x86_64 -kernel build/sched_test.elf -serial stdio -display none -no-reboot -m 128

build/sched_pic_test.elf: tests/sched_pic_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/sched_pic_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-sched-pic-test: build/sched_pic_test.elf
	qemu-system-x86_64 -kernel build/sched_pic_test.elf -serial stdio -display none -no-reboot -m 128

build/pmm_smp_test.elf: tests/pmm_smp_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ap_trampoline.o linker.ld
	$(VELO) build tests/pmm_smp_test.vl $(ASM_OBJS) build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-pmm-smp-test: build/pmm_smp_test.elf
	qemu-system-x86_64 -kernel build/pmm_smp_test.elf -smp 2 -serial stdio -display none -no-reboot -m 128

build/sleep_test.elf: tests/sleep_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/sleep_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-sleep-test: build/sleep_test.elf
	qemu-system-x86_64 -kernel build/sleep_test.elf -serial stdio -display none -no-reboot -m 128

build/smp_test.elf: tests/smp_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ap_trampoline.o linker.ld
	$(VELO) build tests/smp_test.vl $(ASM_OBJS) build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-smp-test: build/smp_test.elf
	qemu-system-x86_64 -kernel build/smp_test.elf -smp 2 -serial stdio -display none -no-reboot -m 128

build/smp_sched_test.elf: tests/smp_sched_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ap_trampoline.o linker.ld
	$(VELO) build tests/smp_sched_test.vl $(ASM_OBJS) build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-smp-sched-test: build/smp_sched_test.elf
	qemu-system-x86_64 -kernel build/smp_sched_test.elf -smp 2 -serial stdio -display none -no-reboot -m 128

build/smp_multi_test.elf: tests/smp_multi_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ap_trampoline.o linker.ld
	$(VELO) build tests/smp_multi_test.vl $(ASM_OBJS) build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-smp-multi-test: build/smp_multi_test.elf
	qemu-system-x86_64 -kernel build/smp_multi_test.elf -smp 3 -serial stdio -display none -no-reboot -m 128

build/smp8_test.elf: tests/smp8_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ap_trampoline.o linker.ld
	$(VELO) build tests/smp8_test.vl $(ASM_OBJS) build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/balance_test.elf: tests/balance_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ap_trampoline.o linker.ld
	$(VELO) build tests/balance_test.vl $(ASM_OBJS) build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-smp8-test: build/smp8_test.elf
	qemu-system-x86_64 -kernel build/smp8_test.elf -smp 8 -serial stdio -display none -no-reboot -m 128

build/mutex_test.elf: tests/mutex_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/mutex_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-mutex-test: build/mutex_test.elf
	qemu-system-x86_64 -kernel build/mutex_test.elf -serial stdio -display none -no-reboot -m 128

build/as_test.elf: tests/as_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/as_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-as-test: build/as_test.elf
	qemu-system-x86_64 -kernel build/as_test.elf -serial stdio -display none -no-reboot -m 128

build/vfs_test.elf: tests/vfs_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/vfs_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-vfs-test: build/vfs_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/vfs_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

run-dev-test: build/dev_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/dev_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

build/user_velo.elf: tests/user_velo.vl tests/user.ld tests/userlib.vl
	VELO_CFLAGS= $(VELO) build tests/user_velo.vl --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_b.elf: tests/user_b.vl tests/user.ld tests/userlib.vl
	VELO_CFLAGS= $(VELO) build tests/user_b.vl --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_c.elf: tests/user_c.vl tests/user.ld tests/userlib.vl
	VELO_CFLAGS= $(VELO) build tests/user_c.vl --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_lib.o: tests/user_lib.c
	$(CROSS) -mno-sse -mno-mmx -mno-sse2 -ffreestanding -nostdlib -c $< -o $@

build/user_vfs.elf: tests/user_vfs.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_vfs.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_argv_stub.o: tests/user_argv_stub.S
	$(CROSS) -c $< -o $@

build/user_argv.elf: tests/user_argv.vl tests/user.ld build/user_lib.o build/user_argv_stub.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_argv.vl build/user_lib.o build/user_argv_stub.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_fault.elf: tests/user_fault.vl tests/user.ld tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_fault.vl --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_sys.elf: tests/user_sys.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_sys.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_env_stub.o: tests/user_env_stub.S
	$(CROSS) -c $< -o $@

build/user_env.elf: tests/user_env.vl tests/user.ld build/user_lib.o build/user_env_stub.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_env.vl build/user_lib.o build/user_env_stub.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_heap.elf: tests/user_heap.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_heap.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_sig_stub.o: tests/user_sig_stub.S
	$(CROSS) -c $< -o $@

build/user_sig.elf: tests/user_sig.vl tests/user.ld build/user_lib.o build/user_sig_stub.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_sig.vl build/user_lib.o build/user_sig_stub.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_pie.elf: tests/user_pie.vl tests/user_pie.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-pie -mno-sse -mno-mmx -mno-sse2" VELO_LDFLAGS="-pie -Wl,-z,noexecstack" $(VELO) build tests/user_pie.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user_pie.ld -o $@

build/user_line.elf: tests/user_line.vl tests/user.ld build/user_lib.o build/user_sig_stub.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_line.vl build/user_lib.o build/user_sig_stub.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_net.elf: tests/user_net.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_net.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_spawn.elf: tests/user_spawn.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_spawn.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_fuzz.elf: tests/user_fuzz.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_fuzz.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_exc.elf: tests/user_exc.vl tests/user.ld build/user_lib.o build/user_sig_stub.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_exc.vl build/user_lib.o build/user_sig_stub.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_shell.elf: tests/user_shell.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_shell.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_fork.elf: tests/user_fork.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_fork.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/user_filemap.elf: tests/user_filemap.vl tests/user.ld build/user_lib.o tests/userlib.vl
	VELO_CFLAGS="-mno-sse -mno-mmx -mno-sse2" $(VELO) build tests/user_filemap.vl build/user_lib.o --freestanding --target x86_64-elf -T tests/user.ld -o $@

build/userfault_test.elf: tests/userfault_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/userfault_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-userfault-test: build/userfault_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/userfault_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

build/argv_test.elf: tests/argv_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/argv_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-argv-test: build/argv_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/argv_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

build/vfs_syscall_test.elf: tests/vfs_syscall_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/vfs_syscall_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-vfs-syscall-test: build/vfs_syscall_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/vfs_syscall_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

build/vfs_write_test.elf: tests/vfs_write_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/vfs_write_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-vfs-write-test: build/vfs_write_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/vfs_write_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

build/kernel_grub.iso: build/kernel.elf build/disk.img build/user_shell.elf tools/grub.cfg
	mkdir -p build/iso/boot/grub
	cp build/kernel.elf build/iso/boot/kernel.elf
	cp build/initrd.bin build/iso/boot/initrd.bin
	cp build/user_shell.elf build/iso/boot/shell.elf
	cp tools/grub.cfg build/iso/boot/grub/grub.cfg
	if command -v grub-mkrescue >/dev/null 2>&1; then grub-mkrescue -o $@ build/iso; else wsl.exe -d Ubuntu -- bash -lc "cd /mnt/c/projects/kernel && grub-mkrescue -o build/kernel_grub.iso build/iso"; fi

build/limine.tar.gz:
	$(PYTHON) tools/fetch_limine.py

build/limine_mbr.img: build/kernel.elf tools/limine.cfg tools/make_limine_mbr.sh build/limine.tar.gz
ifeq ($(OS),Windows_NT)
	wsl.exe -d Ubuntu -- bash /mnt/c/projects/kernel/tools/make_limine_mbr.sh
	tar.exe -xzf build/limine.tar.gz -C build/limine_pkg limine-binary/limine-tool-windows-x86/limine.exe
	build/limine_pkg/limine-binary/limine-tool-windows-x86/limine.exe bios-install build/limine_mbr.img
else
	bash tools/make_limine_mbr.sh
	mkdir -p build/limine_pkg
	tar -xzf build/limine.tar.gz -C build/limine_pkg limine-binary/limine.c limine-binary/limine-bios-hdd.h
	gcc -O2 -o build/limine_pkg/limine build/limine_pkg/limine-binary/limine.c
	build/limine_pkg/limine bios-install build/limine_mbr.img
endif

build/bootinfo_test.elf: tests/bootinfo_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/bootinfo_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/acpi_test.elf: tests/acpi_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/acpi_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/ioapic_test.elf: tests/ioapic_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/ioapic_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/msi_test.elf: tests/msi_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/msi_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/ecam_test.elf: tests/ecam_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/ecam_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/thread_test.elf: tests/thread_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/thread_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/idle_test.elf: tests/idle_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ap_trampoline.o linker.ld
	$(VELO) build tests/idle_test.vl $(ASM_OBJS) build/ap_trampoline.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/sync_test.elf: tests/sync_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/sync_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/mutex2_test.elf: tests/mutex2_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/mutex2_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/reclaim_test.elf: tests/reclaim_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/reclaim_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/user_demand.o: tests/user_demand.S
	$(CROSS) -c $< -o $@

build/demand_test.elf: tests/demand_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o build/user_demand.o linker.ld
	$(VELO) build tests/demand_test.vl $(ASM_OBJS) build/ring3.o build/user_demand.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/aslr_test.elf: tests/aslr_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/aslr_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/user_overflow.o: tests/user_overflow.S
	$(CROSS) -c $< -o $@

build/stack_test.elf: tests/stack_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o build/user_overflow.o linker.ld
	$(VELO) build tests/stack_test.vl $(ASM_OBJS) build/ring3.o build/user_overflow.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/heap2_test.elf: tests/heap2_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/heap2_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/bigmem_test.elf: tests/bigmem_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/bigmem_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/vfsdel_test.elf: tests/vfsdel_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/vfsdel_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/vfsdir_test.elf: tests/vfsdir_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/vfsdir_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/vfssync_test.elf: tests/vfssync_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/vfssync_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/ata2_test.elf: tests/ata2_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/ata2_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/part_test.elf: tests/part_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/part_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/dynload_test.elf: tests/dynload_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/dynload_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/syscall2_test.elf: tests/syscall2_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/syscall2_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/env_test.elf: tests/env_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/env_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/heap3_test.elf: tests/heap3_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/heap3_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/sig_test.elf: tests/sig_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/sig_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/pie_test.elf: tests/pie_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/pie_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/line_test.elf: tests/line_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/line_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/fb2_test.elf: tests/fb2_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/fb2_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/rtc_test.elf: tests/rtc_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/rtc_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/vblk_test.elf: tests/vblk_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/vblk_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/net_test.elf: tests/net_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/net_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/power_test.elf: tests/power_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/power_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/panic2_test.elf: tests/panic2_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/panic2_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/canary_test.elf: tests/canary_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/canary_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/guard_test.elf: tests/guard_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/guard_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/wd_test.elf: tests/wd_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/wd_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/launcher_test.elf: tests/launcher_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/launcher_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/spawn_test.elf: tests/spawn_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/spawn_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/fuzz_test.elf: tests/fuzz_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/fuzz_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/exc_test.elf: tests/exc_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/exc_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/shell_test.elf: tests/shell_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/shell_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/filemap_test.elf: tests/filemap_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/filemap_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/fork_test.elf: tests/fork_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/fork_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/ahci_test.elf: tests/ahci_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/ahci_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/nvme_test.elf: tests/nvme_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/nvme_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/prio_test.elf: tests/prio_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/prio_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/ramdisk_test.elf: tests/ramdisk_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/ramdisk_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/align_test.elf: tests/align_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/align_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/lru_test.elf: tests/lru_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/lru_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/diskfull_test.elf: tests/diskfull_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/diskfull_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/logring_test.elf: tests/logring_test.vl $(VEL_SRCS) $(ASM_OBJS) linker.ld
	$(VELO) build tests/logring_test.vl $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

build/kernel_bootinfo.iso: build/bootinfo_test.elf build/disk.img tools/grub.cfg
	mkdir -p build/iso_bootinfo/boot/grub
	cp build/bootinfo_test.elf build/iso_bootinfo/boot/kernel.elf
	cp tools/grub.cfg build/iso_bootinfo/boot/grub/grub.cfg
	cp build/initrd.bin build/iso_bootinfo/boot/initrd.bin
	if command -v grub-mkrescue >/dev/null 2>&1; then grub-mkrescue -o $@ build/iso_bootinfo; else wsl.exe -d Ubuntu -- bash -lc "cd /mnt/c/projects/kernel && grub-mkrescue -o build/kernel_bootinfo.iso build/iso_bootinfo"; fi

run-grub-test: build/kernel_grub.iso build/disk.img
	qemu-system-x86_64 -cpu max -cdrom build/kernel_grub.iso -boot order=d \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

run-limine-test: build/limine_mbr.img
	qemu-system-x86_64 -cpu max -drive file=build/limine_mbr.img,format=raw,if=ide,index=0 \
	    -boot order=c -serial stdio -display none -no-reboot -m 128

build/limine_uefi.img: build/kernel.elf tools/limine.cfg tools/make_limine_uefi.sh build/limine.tar.gz
ifeq ($(OS),Windows_NT)
	wsl.exe -d Ubuntu -- bash /mnt/c/projects/kernel/tools/make_limine_uefi.sh
else
	bash tools/make_limine_uefi.sh
endif

run-uefi-test: build/limine_uefi.img build/disk.img
	cp build/OVMF_VARS_4M.fd build/OVMF_VARS_RUN.fd
	qemu-system-x86_64 -cpu max \
	    -drive if=pflash,format=raw,readonly=on,file=build/OVMF_CODE_4M.fd \
	    -drive if=pflash,format=raw,file=build/OVMF_VARS_RUN.fd \
	    -drive file=build/limine_uefi.img,format=raw,if=ide,index=0 \
	    -boot order=c -serial stdio -display none -no-reboot -m 128

build/multi_test.elf: tests/multi_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/multi_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-multi-test: build/multi_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/multi_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

build/elfload_test.elf: tests/elfload_test.vl $(VEL_SRCS) $(ASM_OBJS) build/ring3.o linker.ld
	$(VELO) build tests/elfload_test.vl $(ASM_OBJS) build/ring3.o --freestanding \
	    --target x86_64-elf -T linker.ld -o $@

run-elfload-test: build/elfload_test.elf build/disk.img
	qemu-system-x86_64 -kernel build/elfload_test.elf \
	    -drive file=build/disk.img,format=raw,if=ide,index=0 \
	    -serial stdio -display none -no-reboot -m 128

PYTHON ?= python3
build/disk.img: tests/make_disk.py build/user_velo.elf build/user_b.elf build/user_c.elf build/user_vfs.elf build/user_argv.elf build/user_fault.elf build/user_sys.elf build/user_env.elf build/user_heap.elf build/user_sig.elf build/user_pie.elf build/user_line.elf build/user_net.elf build/user_spawn.elf build/user_fuzz.elf build/user_exc.elf build/user_shell.elf build/user_fork.elf build/user_filemap.elf
	$(PYTHON) tests/make_disk.py $@ build/user_velo.elf build/user_b.elf build/user_c.elf build/user_vfs.elf build/user_argv.elf build/user_fault.elf build/user_sys.elf build/user_env.elf build/user_heap.elf build/user_sig.elf build/user_pie.elf build/user_line.elf build/user_net.elf build/user_spawn.elf build/user_fuzz.elf build/user_exc.elf build/user_shell.elf build/user_fork.elf build/user_filemap.elf

audit: build/kernel.elf
	x86_64-elf-nm -u build/kernel.elf; x86_64-elf-readelf -l build/kernel.elf

check:
	$(VELO) check src/kmain.vl --freestanding
	$(VELO) check tests/panic_test.vl --freestanding
	$(VELO) check tests/pf_test.vl --freestanding
	$(VELO) check tests/vmm_test.vl --freestanding
	$(VELO) check tests/heap_test.vl --freestanding
	$(VELO) check tests/dev_test.vl --freestanding
	$(VELO) check tests/elfload_test.vl --freestanding
	$(VELO) check tests/ring3_test.vl --freestanding
	$(VELO) check tests/user_velo.vl --freestanding
	$(VELO) check tests/sched_test.vl --freestanding
	$(VELO) check tests/sleep_test.vl --freestanding
	$(VELO) check tests/smp_test.vl --freestanding
	$(VELO) check tests/smp_sched_test.vl --freestanding
	$(VELO) check tests/mutex_test.vl --freestanding
	$(VELO) check tests/as_test.vl --freestanding
	$(VELO) check tests/multi_test.vl --freestanding
	$(VELO) check tests/user_b.vl --freestanding
	$(VELO) check tests/user_c.vl --freestanding
	$(VELO) check tests/vfs_test.vl --freestanding
	$(VELO) check tests/vfs_syscall_test.vl --freestanding
	$(VELO) check tests/user_vfs.vl --freestanding
	$(VELO) check tests/argv_test.vl --freestanding
	$(VELO) check tests/user_argv.vl --freestanding
	$(VELO) check tests/vfs_write_test.vl --freestanding
	$(VELO) check tests/sched_pic_test.vl --freestanding
	$(VELO) check tests/pmm_smp_test.vl --freestanding
	$(VELO) check tests/smp_multi_test.vl --freestanding
	$(VELO) check tests/smp8_test.vl --freestanding
	$(VELO) check tests/balance_test.vl --freestanding
	$(VELO) check tests/bootinfo_test.vl --freestanding
	$(VELO) check tests/acpi_test.vl --freestanding
	$(VELO) check tests/ioapic_test.vl --freestanding
	$(VELO) check tests/msi_test.vl --freestanding
	$(VELO) check tests/ecam_test.vl --freestanding
	$(VELO) check tests/thread_test.vl --freestanding
	$(VELO) check tests/idle_test.vl --freestanding
	$(VELO) check tests/sync_test.vl --freestanding
	$(VELO) check tests/mutex2_test.vl --freestanding
	$(VELO) check tests/reclaim_test.vl --freestanding
	$(VELO) check tests/demand_test.vl --freestanding
	$(VELO) check tests/aslr_test.vl --freestanding
	$(VELO) check tests/stack_test.vl --freestanding
	$(VELO) check tests/heap2_test.vl --freestanding
	$(VELO) check tests/bigmem_test.vl --freestanding
	$(VELO) check tests/vfsdel_test.vl --freestanding
	$(VELO) check tests/vfsdir_test.vl --freestanding
	$(VELO) check tests/vfssync_test.vl --freestanding
	$(VELO) check tests/ata2_test.vl --freestanding
	$(VELO) check tests/part_test.vl --freestanding
	$(VELO) check tests/dynload_test.vl --freestanding
	$(VELO) check tests/syscall2_test.vl --freestanding
	$(VELO) check tests/env_test.vl --freestanding
	$(VELO) check tests/heap3_test.vl --freestanding
	$(VELO) check tests/sig_test.vl --freestanding
	$(VELO) check tests/pie_test.vl --freestanding
	$(VELO) check tests/line_test.vl --freestanding
	$(VELO) check tests/fb2_test.vl --freestanding
	$(VELO) check tests/rtc_test.vl --freestanding
	$(VELO) check tests/vblk_test.vl --freestanding
	$(VELO) check tests/net_test.vl --freestanding
	$(VELO) check tests/power_test.vl --freestanding
	$(VELO) check tests/panic2_test.vl --freestanding
	$(VELO) check tests/canary_test.vl --freestanding
	$(VELO) check tests/guard_test.vl --freestanding
	$(VELO) check tests/wd_test.vl --freestanding
	$(VELO) check tests/launcher_test.vl --freestanding
	$(VELO) check tests/spawn_test.vl --freestanding
	$(VELO) check tests/fuzz_test.vl --freestanding
	$(VELO) check tests/exc_test.vl --freestanding
	$(VELO) check tests/shell_test.vl --freestanding
	$(VELO) check tests/fork_test.vl --freestanding
	$(VELO) check tests/filemap_test.vl --freestanding
	$(VELO) check tests/user_filemap.vl --freestanding
	$(VELO) check tests/ahci_test.vl --freestanding
	$(VELO) check tests/nvme_test.vl --freestanding
	$(VELO) check tests/prio_test.vl --freestanding
	$(VELO) check tests/ramdisk_test.vl --freestanding
	$(VELO) check tests/align_test.vl --freestanding
	$(VELO) check tests/lru_test.vl --freestanding
	$(VELO) check tests/diskfull_test.vl --freestanding
	$(VELO) check tests/logring_test.vl --freestanding
	$(VELO) check tests/userfault_test.vl --freestanding
	$(VELO) check tests/user_fault.vl --freestanding
	$(PYTHON) tests/host_check.py

host-check:
	$(PYTHON) tests/host_check.py

clean-cache:
	rm -rf .velo_cache

test: clean-cache all build/panic_test.elf build/pf_test.elf build/vmm_test.elf build/heap_test.elf build/dev_test.elf build/ring3_test.elf build/elfload_test.elf build/sched_test.elf build/sched_pic_test.elf build/sleep_test.elf build/smp_test.elf build/smp_sched_test.elf build/mutex_test.elf build/as_test.elf build/multi_test.elf build/vfs_test.elf build/vfs_syscall_test.elf build/argv_test.elf build/vfs_write_test.elf build/pmm_smp_test.elf build/smp_multi_test.elf build/smp8_test.elf build/balance_test.elf build/userfault_test.elf build/bootinfo_test.elf build/acpi_test.elf build/ioapic_test.elf build/msi_test.elf build/ecam_test.elf build/thread_test.elf build/idle_test.elf build/sync_test.elf build/mutex2_test.elf build/reclaim_test.elf build/demand_test.elf build/aslr_test.elf build/stack_test.elf build/heap2_test.elf build/bigmem_test.elf build/vfsdel_test.elf build/vfsdir_test.elf build/vfssync_test.elf build/ata2_test.elf build/part_test.elf build/dynload_test.elf build/syscall2_test.elf build/env_test.elf build/heap3_test.elf build/sig_test.elf build/pie_test.elf build/line_test.elf build/fb2_test.elf build/rtc_test.elf build/vblk_test.elf build/net_test.elf build/power_test.elf build/panic2_test.elf build/canary_test.elf build/guard_test.elf build/wd_test.elf build/launcher_test.elf build/spawn_test.elf build/fuzz_test.elf build/exc_test.elf build/prio_test.elf build/ramdisk_test.elf build/align_test.elf build/lru_test.elf build/diskfull_test.elf build/logring_test.elf build/shell_test.elf build/ahci_test.elf build/nvme_test.elf build/fork_test.elf build/filemap_test.elf build/limine_uefi.img build/disk.img
	$(PYTHON) tests/run_all.py

clean:
	rm -rf build .velo_cache

.PHONY: all run run-panic-test run-pf-test run-vmm-test run-heap-test run-dev-test run-ring3-test run-elfload-test run-sched-test run-sched-pic-test run-sleep-test run-smp-test run-smp-sched-test run-mutex-test run-as-test run-multi-test run-vfs-test run-vfs-syscall-test run-argv-test run-vfs-write-test run-pmm-smp-test run-smp-multi-test run-userfault-test run-grub-test run-limine-test run-uefi-test audit check test clean clean-cache host-check
