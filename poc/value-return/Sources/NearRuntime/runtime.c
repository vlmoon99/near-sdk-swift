// The few libc symbols Embedded Swift needs on wasm32-unknown-none-wasm.
// No WASI and no libc: the module must import nothing but NEAR's `env`.
//
// Allocator: a bump allocator. NEAR runs every method call in a fresh wasm
// instance, so memory is never reused and free() is a no-op.
#include <stddef.h>
#include <stdint.h>

extern unsigned char __heap_base;  // set by wasm-ld: first byte after data + stack
static size_t heap_top = 0;

int posix_memalign(void **out, size_t align, size_t size) {
  if (heap_top == 0) heap_top = (size_t)&__heap_base;
  size_t p = (heap_top + align - 1) & ~(align - 1);
  if (size > SIZE_MAX - p) return 12; /* ENOMEM */
  size_t end = p + size;
  size_t have = __builtin_wasm_memory_size(0) * 65536;
  if (end > have) {
    size_t pages = (end - have + 65535) / 65536;
    if (__builtin_wasm_memory_grow(0, pages) == (size_t)-1) return 12; /* ENOMEM */
  }
  heap_top = end;
  *out = (void *)p;
  return 0;
}
void free(void *p) { (void)p; }

// libc memory routines that Swift's runtime calls. Byte loops keep this tiny;
// build with -fno-builtin so clang does not turn them back into calls.
void *memcpy(void *dst, const void *src, size_t n) {
  unsigned char *d = dst; const unsigned char *s = src;
  while (n--) *d++ = *s++;
  return dst;
}
void *memmove(void *dst, const void *src, size_t n) {
  unsigned char *d = dst; const unsigned char *s = src;
  if (d < s) { while (n--) *d++ = *s++; }
  else { d += n; s += n; while (n--) *--d = *--s; }
  return dst;
}
void *memset(void *dst, int c, size_t n) {
  unsigned char *d = dst;
  while (n--) *d++ = (unsigned char)c;
  return dst;
}
int memcmp(const void *a, const void *b, size_t n) {
  const unsigned char *x = a, *y = b;
  for (; n; n--, x++, y++) if (*x != *y) return *x - *y;
  return 0;
}
