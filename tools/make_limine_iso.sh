#!/bin/bash
set -e
cd /mnt/c/projects/kernel
mkdir -p /tmp/limine && tar -xzf build/limine.tar.gz -C /tmp/limine
mkdir -p build/iso_limine/boot
cp /tmp/limine/limine-binary/limine-bios-cd.bin build/iso_limine/boot/
cp build/kernel.elf build/iso_limine/kernel.elf
cp tools/limine.cfg build/iso_limine/limine.cfg
cp tools/limine.cfg build/iso_limine/boot/limine.cfg
xorriso -as mkisofs -b boot/limine-bios-cd.bin -no-emul-boot -boot-load-size 4 \
  -boot-info-table --protective-msdos-label build/iso_limine \
  -o build/kernel_limine.iso 2>&1 | tail -2
ls -la build/kernel_limine.iso
