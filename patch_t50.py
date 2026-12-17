import pathlib

new_top = pathlib.Path('panic_new.c').read_text(encoding='utf-8')
old = pathlib.Path('panic.c').read_text(encoding='utf-8')
marker = '/*\n * Freestanding string/memory helpers'
idx = old.index(marker)
# back up to the blank line before the comment block
tail = old[idx:]
out = new_top.rstrip() + '\n\n' + tail
pathlib.Path('panic.c').write_text(out, encoding='utf-8')
print('panic.c spliced, tail bytes:', len(tail))

# serial_putc_raw bounded poll
p = pathlib.Path('src/drivers/serial.vl')
t = p.read_text(encoding='utf-8')
a = '''act serial_putc_raw(ch: u8) -> void {
    // Poll Line Status Register THR-empty bit (0x20); preserved because
    // asm(...) lowers to __asm__ __volatile__.
    loop (inb(0x3FD as u16) & (0x20 as u8)) == (0 as u8) {
    }
    outb(0x3F8 as u16, ch)
}'''
b = '''act serial_putc_raw(ch: u8) -> void {
    // Poll Line Status Register THR-empty bit (0x20), bounded
    // (T50: a dead UART must not hang panic paths); preserved
    // because asm(...) lowers to __asm__ __volatile__.
    mut guard: u64 = 0 as u64
    loop (inb(0x3FD as u16) & (0x20 as u8)) == (0 as u8) and guard < (1000000 as u64) {
        guard += 1
    }
    outb(0x3F8 as u16, ch)
}'''
assert a in t
t = t.replace(a, b, 1)
p.write_text(t, encoding='utf-8')
print('serial.vl bounded THR poll')
