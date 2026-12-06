// project-gp100 :: read-only MMIO peek of the GP100 register blocks that decide the SM count.
//
// WHY: cudaDeviceProp/NVML only repeat what the driver chose to publish. This reads the same
// registers the driver reads, straight from BAR0, so "56" can be checked against silicon.
//
// SAFETY: only PMC boot, PFUSE and PGRAPH-hub offsets are touched — all read-only, all
// documented in envytools/nouveau. No write path exists in this binary. Reads are done twice
// and compared; a mismatch is reported instead of being hidden.
//
// Build: gcc -O2 -o mmio_peek mmio_peek.c
// Run:   sudo ./mmio_peek [0000:03:00.0]
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/mman.h>

#define BAR0_SIZE (16u << 20)

struct probe { const char *name; uint32_t off; const char *note; };

static const struct probe PROBES[] = {
  /* ---- identity / boot -------------------------------------------------------------- */
  {"PMC_BOOT_0",        0x000000, "chipset = (v & 0x1ff00000) >> 20  -> 0x130 = GP100"},
  /* ---- design (maximum) topology, PFUSE/PUNITS block -------------------------------- */
  {"PUNITS_GPC_COUNT",  0x022430, "design GPC count (envytools rnndb/bus/punits.xml:37)"},
  {"PUNITS_TPC_PER_GPC",0x022434, "design TPCs per GPC (punits.xml:38)"},
  {"PUNITS_FUSE_CTRL",  0x022400, "bit11 = FUSE_READOUT_ENABLE (punits.xml:12-14)"},
  /* ---- the disable-mask candidates (nvdebug, pre-Ampere) ---------------------------- */
  {"FUSE_GPC_DISABLE",  0x021c1c, "GPC disable mask  (nvdebug nvdebug.h:930) CLAIMED"},
  {"FUSE_TPC_DIS_0",    0x021c38, "TPC disable mask, GPC0 (nvdebug.h:931), +4 per GPC"},
  {"FUSE_TPC_DIS_1",    0x021c3c, "TPC disable mask, GPC1"},
  {"FUSE_TPC_DIS_2",    0x021c40, "TPC disable mask, GPC2"},
  {"FUSE_TPC_DIS_3",    0x021c44, "TPC disable mask, GPC3"},
  {"FUSE_TPC_DIS_4",    0x021c48, "TPC disable mask, GPC4"},
  {"FUSE_TPC_DIS_5",    0x021c4c, "TPC disable mask, GPC5"},
  /* ---- live (post-init) topology, PGRAPH hub --------------------------------------- */
  {"PGRAPH_GPC_COUNT",  0x409604, "live GPC count, bits 4:0 (nouveau gr/gf100.c:2010)"},
  {"PGRAPH_RED_SWITCH", 0x409614, "POWER/ENABLE_GPC bits (ctxctl.xml:259-268)"},
  {"PGRAPH_TPC_GPC0",   0x502608, "live TPC count GPC0 (GPC_UNIT(0,0x2608))"},
  {"PGRAPH_TPC_GPC1",   0x50a608, "GPC_UNIT(1,0x2608) = 0x500000 + 1*0x8000 + 0x2608"},
  {"PGRAPH_TPC_GPC2",   0x512608, "GPC_UNIT(2,...)"},
  {"PGRAPH_TPC_GPC3",   0x51a608, "GPC_UNIT(3,...)"},
  {"PGRAPH_TPC_GPC4",   0x522608, "GPC_UNIT(4,...)"},
  {"PGRAPH_TPC_GPC5",   0x52a608, "GPC_UNIT(5,...)"},
};

int main(int argc, char **argv) {
  const char *dev = argc > 1 ? argv[1] : "0000:03:00.0";
  char path[256];
  snprintf(path, sizeof path, "/sys/bus/pci/devices/%s/resource0", dev);

  int fd = open(path, O_RDONLY | O_SYNC);
  if (fd < 0) { fprintf(stderr, "open %s: %s\n", path, strerror(errno)); return 1; }

  void *bar = mmap(NULL, BAR0_SIZE, PROT_READ, MAP_SHARED, fd, 0);
  if (bar == MAP_FAILED) {
    fprintf(stderr, "mmap BAR0 (%u MiB): %s  (needs root; may need the driver unbound)\n",
            BAR0_SIZE >> 20, strerror(errno));
    return 2;
  }
  volatile uint32_t *r = (volatile uint32_t *)bar;

  printf("BAR0 peek of %s (read-only, %u MiB)\n\n", dev, BAR0_SIZE >> 20);
  printf("%-20s %-10s %-10s %s\n", "register", "offset", "value", "meaning");

  int bad = 0;
  for (size_t i = 0; i < sizeof PROBES / sizeof PROBES[0]; ++i) {
    const struct probe *p = &PROBES[i];
    uint32_t a = r[p->off >> 2];
    usleep(2000);
    uint32_t b = r[p->off >> 2];
    if (a != b) { printf("%-20s 0x%06x   0x%08x != 0x%08x  UNSTABLE\n", p->name, p->off, a, b);
                  bad = 1; continue; }
    printf("%-20s 0x%06x   0x%08x   %s\n", p->name, p->off, a, p->note);
    if (a == 0xffffffff) bad = 1;
  }

  // derived summary, computed from the raw values above (re-read once for clarity)
  uint32_t boot = r[0x000000 >> 2];
  uint32_t dgpc = r[0x022430 >> 2], dtpc = r[0x022434 >> 2];
  uint32_t lgpc = r[0x409604 >> 2] & 0x1f;
  uint32_t tpc[6];
  for (int g = 0; g < 6; ++g) tpc[g] = r[(0x502608 + g * 0x8000) >> 2] & 0xff;

  printf("\n--- derived ---\n");
  printf("chipset id (PMC_BOOT_0)      : 0x%x %s\n", (boot & 0x1ff00000) >> 20,
         ((boot & 0x1ff00000) >> 20) == 0x130 ? "(GP100, as expected)" : "(NOT 0x130)");
  printf("design topology              : %u GPC x %u TPC = %u TPC = %u SMs\n",
         dgpc, dtpc, dgpc * dtpc, dgpc * dtpc * 2);
  printf("live  topology (PGRAPH)      : %u GPC", lgpc);
  unsigned tot = 0;
  for (int g = 0; g < 6; ++g) tot += (tpc[g] == 0xff ? 0 : tpc[g]);
  printf(", TPC per GPC =");
  for (int g = 0; g < 6; ++g) printf(" %u", tpc[g]);
  printf("  -> total %u TPC = %u SMs\n", tot, tot * 2);
  printf("fuse GPC disable mask        : 0x%08x\n", r[0x021c1c >> 2]);
  printf("fuse readout enable (bit 11) : %s\n",
         (r[0x022400 >> 2] & 0x800) ? "SET" : "clear");
  printf("\n%s\n", bad ? "WARNING: some reads were 0xffffffff or unstable — interpret with care."
                      : "all reads stable and plausible.");
  munmap(bar, BAR0_SIZE);
  close(fd);
  return 0;
}
