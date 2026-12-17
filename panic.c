/*
 * panic.c — strong velo_kernel_panic override (ROADMAP M0/M2, T50).
 *
 * runtime/velo_freestanding.h provides a WEAK default that discards the
 * message and loops on `hlt`. Every bounds/div/zone failure in
 * freestanding Velo code routes here, so this strong symbol replaces it
 * at link time and writes the message to COM1 (0x3F8) by direct port
 * I/O — no libc, no Velo runtime state, usable before kmain runs.
 * Deliberately does NOT include velo_freestanding.h; it publishes the
 * same `void velo_kernel_panic(const char *)` C ABI the header expects.
 *
 * T50 hardening:
 *  - nested-panic guard: a panic raised while already panicking emits
 *    a bare NESTED marker and halts immediately (no recursion);
 *  - every THR poll is bounded (a dead UART cannot hang the panic
 *    path forever — the byte is written anyway after the timeout);
 *  - the message is capped at 512 bytes (a non-terminated buffer
 *    cannot spew forever);
 *  - the message is mirrored to the VGA text buffer (red-on-white,
 *    rows 22+) so a panic stays visible even if COM1 is dead.
 */

static volatile int in_panic = 0;

static void com1_putc(char c)
{
    unsigned short lsr = 0x3FD;
    unsigned short thr = 0x3F8;
    unsigned char status;
    int guard = 0;

    /* Poll Line Status Register THR-empty bit (0x20), bounded. */
    do {
        __asm__ __volatile__("inb %1, %0" : "=a"(status) : "Nd"(lsr));
        if (++guard > 100000) {
            break;
        }
    } while ((status & 0x20) == 0);

    __asm__ __volatile__("outb %0, %1" : : "a"((unsigned char)c), "Nd"(thr));
}

static void vga_write2(const char *a, const char *b, int max)
{
    volatile unsigned short *vga = (volatile unsigned short *)0xB8000;
    int row = 22;
    int col = 0;
    int n = 0;
    const char *s;
    int pass;

    for (pass = 0; pass < 2; pass++) {
        s = (pass == 0) ? a : b;
        if (!s) {
            continue;
        }
        while (*s && n < max) {
            char c = *s++;
            n++;
            if (c == '\r') {
                continue;
            }
            if (c == '\n') {
                row++;
                col = 0;
                continue;
            }
            if (col >= 80) {
                row++;
                col = 0;
            }
            if (row >= 25) {
                return;
            }
            vga[row * 80 + col] =
                (unsigned short)((unsigned char)c) | (0x4F00);
            col++;
        }
    }
}

static void panic_halt(void)
{
    for (;;) {
        __asm__ __volatile__("cli; hlt");
    }
}

void velo_kernel_panic(const char *msg)
{
    const char *prefix = "\r\n[velo panic] ";
    const char *p;
    int n;

    if (in_panic) {
        com1_putc('N');
        com1_putc('E');
        com1_putc('S');
        com1_putc('T');
        com1_putc('E');
        com1_putc('D');
        com1_putc('\r');
        com1_putc('\n');
        vga_write2("NESTED PANIC", 0, 12);
        panic_halt();
    }
    in_panic = 1;

    p = prefix;
    while (*p) {
        com1_putc(*p++);
    }
    n = 0;
    if (msg) {
        p = msg;
        while (*p && n < 512) {
            com1_putc(*p++);
            n++;
        }
    }
    com1_putc('\r');
    com1_putc('\n');

    vga_write2("[velo panic] ", msg, 13 + 512);
    panic_halt();
}

/* Stack-canary failure (T51): GCC calls this when a function's
 * canary (from __stack_chk_guard, randomized in boot.S) does not
 * match. Route through the panic printer (its nested guard makes
 * re-entry from here safe) and never return. */
void __stack_chk_fail(void)
{
    velo_kernel_panic("[stack] stack canary corrupted");
    for (;;) {
        __asm__ __volatile__("cli; hlt");
    }
}

/*
 * Freestanding string/memory helpers (ROADMAP M4).
 *
 * GCC's RTL can emit calls to memset/memcpy/memmove even with
 * -ffreestanding -fno-builtin (e.g. zero-initialising a large local
 * array in heap_test.vl), and -nostdlib provides none of them.
 * The velo_freestanding.h macro renames only source-level calls in
 * its own TU; compiler-synthesised calls use these real symbols.
 */
void *memset(void *dst, int val, unsigned long n)
{
    unsigned char *d = (unsigned char *)dst;
    unsigned char v = (unsigned char)val;
    while (n--) {
        *d++ = v;
    }
    return dst;
}

void *memcpy(void *dst, const void *src, unsigned long n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    while (n--) {
        *d++ = *s++;
    }
    return dst;
}

void *memmove(void *dst, const void *src, unsigned long n)
{
    unsigned char *d = (unsigned char *)dst;
    const unsigned char *s = (const unsigned char *)src;
    if (d < s) {
        while (n--) {
            *d++ = *s++;
        }
    } else {
        d += n;
        s += n;
        while (n--) {
            *--d = *--s;
        }
    }
    return dst;
}

/* Must stay at end-of-file: a mid-file .section switch would divert
 * all following functions into the note section. */
__asm__(".section .note.GNU-stack,\"\",@progbits");
