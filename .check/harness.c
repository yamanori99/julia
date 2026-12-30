// Random calls on an ios_t whose descriptor fails, with write() and lseek() replaced.
// Build with -fsanitize=address,undefined. Usage: h FIRST LAST
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/syscall.h>
#include "dtypes.h"
#include "ios.h"

static long budget = -1;      // bytes that write() still accepts; -1: no limit
static int noseek = 0;        // lseek() fails as on a pipe
static long calls = 0;
ssize_t write(int fd, const void *buf, size_t n)
{
    if (++calls > 10000000) { fprintf(stderr, "write called too often\n"); abort(); }
    if (budget == 0) { errno = ENOSPC; return -1; }
    if (budget > 0 && (size_t)budget < n) n = budget;
    if (budget > 0) budget -= n;
    return syscall(SYS_write, fd, buf, n);
}
off_t lseek(int fd, off_t off, int wh)
{
    if (noseek) { errno = ESPIPE; return -1; }
    return syscall(SYS_lseek, fd, off, wh);
}
int utf8proc_charwidth(int c) { (void)c; return 1; }
void sleep_ms(int ms) { (void)ms; }

static uint64_t rs;
static uint64_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return rs; }
static long rin(long a, long b) { return a + (long)(rnd() % (uint64_t)(b - a + 1)); }

#define MAXF (1 << 21)
static unsigned char model[MAXF]; // 0: unknown
static long mlen;
static void put(long p, const unsigned char *d, long n, int known)
{
    if (p + n > MAXF) { fprintf(stderr, "model too small\n"); exit(2); }
    if (p + n > mlen) { memset(model + mlen, 0, p + n - mlen); mlen = p + n; }
    if (known) memcpy(model + p, d, n); else memset(model + p, 0, n);
}
static int bad;
static char trace[1 << 16]; static int tl;
static void tr(const char *fmt, long a, long b)
{
    if (tl < (int)sizeof(trace) - 100) tl += snprintf(trace + tl, 100, fmt, a, b);
}
static void fail(long seed, const char *what)
{
    if (!bad) fprintf(stderr, "seed %ld: %s\n  %s\n", seed, what, trace);
    bad = 1;
}
static void check(ios_t *s, long seed)
{
    if (s->ndirty < 0 || s->ndirty > s->size || s->size > s->maxsize || s->bpos < 0 || s->bpos > s->maxsize)
        { tr("| ndirty %ld size %ld ", (long)s->ndirty, (long)s->size); tr("bpos %ld maxsize %ld", (long)s->bpos, (long)s->maxsize); fail(seed, "fields out of range"); }
}
static void checkread(long seed, long p, const unsigned char *d, long n)
{
    for (long i = 0; i < n; i++)
        if (p + i < mlen && model[p + i] != 0 && model[p + i] != d[i]) { fail(seed, "read wrong data"); return; }
}

static int run(long seed)
{
    static unsigned char d[200000], rb[200000];
    rs = seed * 0x9E3779B97F4A7C15ull + 1; mlen = 0; bad = 0; tl = 0; trace[0] = 0; budget = -1; calls = 0;
    char path[] = "./fXXXXXX"; int fd = mkstemp(path);
    ios_t s; ios_fd(&s, fd, 1, 0);
    static const long sizes[] = {1, 8, 100, 5000, 20000, 40000, 100000};
    int steps = rin(5, 60);
    for (int i = 0; i < steps && !bad; i++) {
        int k = rin(1, getenv("NOTRUNC") ? 19 : 20); long n = sizes[rin(0, 6)], back = rin(1, 300);
        for (long j = 0; j < n; j++) d[j] = 1 + rnd() % 255;
        if (rin(0, 9) == 0) d[rin(0, n - 1)] = '\n';
        long p = ios_pos(&s);
        if (k == 1) { budget = -1; tr("WORKS ", 0, 0); }
        else if (k == 2) { long bb = rin(0, 3) ? rin(0, 60000) : 0; if (!getenv("NOFAIL")) budget = bb; tr("BUDGET%ld ", budget, 0); }
        else if (k <= 7) {
            size_t m = ios_write(&s, (char*)d, n); tr("write%ld=%ld ", n, m);
            if (m == (size_t)n) { put(p, d, n, 1); if (ios_pos(&s) != p + n) fail(seed, "position after write"); }
            else put(p, d, n, 0);
        }
        else if (k == 8) { int r = ios_putc(d[0], &s); tr("putc=%ld ", r, 0); if (r == 1) put(p, d, 1, 1); }
        else if (k == 9) { tr("flush=%ld ", ios_flush(&s), 0); }
        else if (k == 10) { tr("skip-%ld=%ld ", back, ios_skip(&s, -back)); }
        else if (k == 11) { tr("skip%ld=%ld ", back, ios_skip(&s, back)); }
        else if (k == 12) { long to = rin(0, mlen > 0 ? mlen : 1); tr("seek%ld=%ld ", to, ios_seek(&s, to)); }
        else if (k == 13) { tr("seekend=%ld ", ios_seek_end(&s), 0); }
        else if (k == 14) { size_t m = rin(0, 1) ? ios_read(&s, (char*)rb, n) : ios_readall(&s, (char*)rb, n); tr("read%ld=%ld ", n, m); checkread(seed, p, rb, m); }
        else if (k == 15) { int c = ios_getc(&s); tr("getc=%ld ", c, 0); unsigned char ch = c; if (c != IOS_EOF) checkread(seed, p, &ch, 1); }
        else if (k == 16) { int c = ios_peekc(&s); tr("peekc=%ld ", c, 0); unsigned char ch = c; if (c != IOS_EOF) checkread(seed, p, &ch, 1); }
        else if (k == 17) { // as jl_ios_buffer_n does
            size_t space, ret, want = rin(1, 8); int turns = 0;
            do { space = (size_t)(s.size - s.bpos); ret = ios_readprep(&s, want); if (ret <= space && ret < want) break;
                 if (++turns > 100000) { fail(seed, "readprep loop"); break; } } while (ret < want);
            tr("bufn%ld=%ld ", want, ret);
        }
        else if (k == 18) { tr("eof=%ld ", ios_eof_blocking(&s), 0); }
        else if (k == 19) {
            ios_t dest; ios_mem(&dest, 0); size_t m = ios_copyuntil(&dest, &s, '\n', 1); tr("copyuntil=%ld ", m, 0);
            checkread(seed, p, (unsigned char*)dest.buf, m < (size_t)dest.size ? m : dest.size); ios_close(&dest);
        }
        else { long to = rin(0, mlen > 0 ? mlen : 1); if (p > to && ios_seek(&s, to) != 0) continue; int r = ios_trunc(&s, to); tr("trunc%ld=%ld ", to, r);
               if (r == 0) { if (to < mlen) mlen = to; else put(mlen, d, to - mlen, 0); } }
        check(&s, seed);
    }
    budget = -1;
    if (ios_close(&s) != 0) fail(seed, "close failed although writing works");
    long len = lseek(fd, 0, SEEK_END); unsigned char *f = malloc(len + 1);
    if (pread(fd, f, len, 0) != len) fail(seed, "pread");
    for (long i = 0; i < mlen && !bad; i++)
        if (model[i] != 0 && (i >= len || f[i] != model[i])) { tr("| file %ld, first difference %ld", len, i); fail(seed, "file differs"); }
    free(f); close(fd); unlink(path);
    return bad;
}

// A flush that writes a part and then fails, with the position inside that part, on a
// descriptor that cannot seek: nothing may be written twice.
static int pipe_case(void)
{
    char path[] = "./pXXXXXX"; int fd = mkstemp(path);
    fcntl(fd, F_SETFL, O_APPEND);
    ios_t s; ios_fd(&s, fd, 0, 0);
    unsigned char d[1000], f[4000]; for (int i = 0; i < 1000; i++) d[i] = 1 + i % 251;
    noseek = 1; budget = -1;
    ios_write(&s, (char*)d, 1000); ios_skip(&s, -900);
    budget = 500; int r1 = ios_flush(&s); budget = -1; int r2 = ios_flush(&s); ios_close(&s);
    noseek = 0;
    long len = pread(fd, f, sizeof(f), 0); close(fd); unlink(path);
    int ok = r1 != 0 && r2 == 0 && len == 1000 && memcmp(f, d, 1000) == 0;
    printf("pipe case: first flush %d, second %d, %ld bytes, %s\n", r1, r2, len, ok ? "ok" : "WRONG");
    return !ok;
}

int main(int argc, char **argv)
{
    long a = atol(argv[1]), b = atol(argv[2]), nbad = 0;
    for (long seed = a; seed <= b; seed++) nbad += run(seed);
    printf("seeds %ld:%ld, bad: %ld\n", a, b, nbad);
    return (nbad != 0) | pipe_case();
}
