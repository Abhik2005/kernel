/*
 * user_lib.c — freestanding memory helpers for Velo user ELFs (M21).
 *
 * GCC RTL may emit memset/memcpy calls even under
 * -ffreestanding -fno-builtin (e.g. zero-initialising local arrays
 * in user_vfs.vl); the user linker script is -nostdlib, so provide
 * the three helpers here and link this object into user ELFs that
 * need them.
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
