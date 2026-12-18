#!/bin/bash
# Build the Limine UEFI boot image (GPT ESP with BOOTX64.EFI) and
# copy OVMF firmware into build/ for QEMU pflash use. Runs on
# Linux/WSL (needs mtools, sgdisk, /usr/share/OVMF from the
# ovmf apt package); the Makefile invokes it via wsl.exe on
# Windows and directly elsewhere.
set -ex
export MTOOLS_SKIP_CHECK=1
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p /tmp/limine && tar -xzf build/limine.tar.gz -C /tmp/limine
IMG=build/limine_uefi.img
rm -f "$IMG"
truncate -s 64M "$IMG"
sgdisk --clear --new=1:2048:0 --typecode=1:ef00 --change-name=1:boot "$IMG" >/dev/null
mformat -i "$IMG"@@1048576 -F -T 129024 :: </dev/null
mmd -i "$IMG"@@1048576 ::/EFI </dev/null
mmd -i "$IMG"@@1048576 ::/EFI/BOOT </dev/null
mcopy -o -i "$IMG"@@1048576 /tmp/limine/limine-binary/BOOTX64.EFI ::/EFI/BOOT/BOOTX64.EFI </dev/null
mcopy -o -i "$IMG"@@1048576 build/kernel.elf ::/kernel.elf </dev/null
mcopy -o -i "$IMG"@@1048576 tools/limine.cfg ::/limine.conf </dev/null
mcopy -o -i "$IMG"@@1048576 tools/limine.cfg ::/limine.cfg </dev/null
mdir -i "$IMG"@@1048576 -/ :: </dev/null
cp /usr/share/OVMF/OVMF_CODE_4M.fd build/OVMF_CODE_4M.fd
cp /usr/share/OVMF/OVMF_VARS_4M.fd build/OVMF_VARS_4M.fd
ls -la "$IMG" build/OVMF_CODE_4M.fd build/OVMF_VARS_4M.fd
