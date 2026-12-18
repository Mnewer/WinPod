// Extract every dylib from a dyld shared cache with Xcode's dsc_extractor.bundle.
// Usage: dsc_extract <cache> <outdir>
#include <dlfcn.h>
#include <stdio.h>
typedef int (*extract_fn)(const char *cache, const char *out, void (^progress)(unsigned, unsigned));
int main(int argc, char **argv) {
  if (argc != 3) { fprintf(stderr, "usage: %s <cache> <outdir>\n", argv[0]); return 2; }
  const char *b = "/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/usr/lib/dsc_extractor.bundle";
  void *h = dlopen(b, RTLD_LAZY);
  if (!h) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }
  extract_fn f = (extract_fn)dlsym(h, "dyld_shared_cache_extract_dylibs_progress");
  if (!f) { fprintf(stderr, "dlsym failed\n"); return 1; }
  int r = f(argv[1], argv[2], ^(unsigned c, unsigned t) { if (c % 50 == 0) fprintf(stderr, "%u/%u\n", c, t); });
  fprintf(stderr, "result=%d\n", r);
  return r;
}
