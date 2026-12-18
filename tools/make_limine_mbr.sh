#!/bin/bash
set -ex
export MTOOLS_SKIP_CHECK=1
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p /tmp/limine && tar -xzf build/limine.tar.gz -C /tmp/limine
IMG=build/limine_mbr.img
rm -f "$IMG"
truncate -s 64M "$IMG"
printf 'label: dos\nstart=2048, size=126976, type=c, bootable\n' | sfdisk "$IMG"
mformat -i "$IMG"@@1048576 -F -T 126976 :: </dev/null
mcopy -o -i "$IMG"@@1048576 build/kernel.elf ::/kernel.elf </dev/null
mcopy -o -i "$IMG"@@1048576 tools/limine.cfg ::/limine.cfg </dev/null
mcopy -o -i "$IMG"@@1048576 tools/limine.cfg ::/limine.conf </dev/null
mcopy -o -i "$IMG"@@1048576 /tmp/limine/limine-binary/limine-bios.sys ::/limine-bios.sys </dev/null
mmd -i "$IMG"@@1048576 ::/boot </dev/null
mcopy -o -i "$IMG"@@1048576 build/kernel.elf ::/boot/kernel.elf </dev/null
mcopy -o -i "$IMG"@@1048576 tools/limine.cfg ::/boot/limine.cfg </dev/null
mcopy -o -i "$IMG"@@1048576 tools/limine.cfg ::/boot/limine.conf </dev/null
mcopy -o -i "$IMG"@@1048576 /tmp/limine/limine-binary/limine-bios.sys ::/boot/limine-bios.sys </dev/null
mdir -i "$IMG"@@1048576 -/ :: </dev/null
ls -la "$IMG"
