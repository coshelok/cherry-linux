"""Exercise bootstrap failure paths without mounting anything on the host."""

import json
from pathlib import Path
import subprocess
import tempfile
import unittest


PROJECT = Path(__file__).resolve().parents[1]


class BootInitTests(unittest.TestCase):
    def run_boot_test(self, source):
        source = source.replace("BOOT_SOURCE", json.dumps(str(PROJECT / "src/boot_init.c")))
        with tempfile.TemporaryDirectory(prefix="cherry-boot-test-") as tmp:
            src = Path(tmp) / "test.c"
            binary = Path(tmp) / "test"
            src.write_text(source)
            subprocess.run(["gcc", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                            str(src), "-o", str(binary)], check=True)
            return subprocess.run([str(binary)], capture_output=True, timeout=5)

    def test_slow_boot_media_scan_counts_towards_deadline(self):
        result = self.run_boot_test(r'''
#define main cherry_boot_main
#define stat(...) boot_test_stat(__VA_ARGS__)
#define opendir boot_test_opendir
#define usleep boot_test_sleep
#define clock_gettime boot_test_clock
#include BOOT_SOURCE
#undef main
#include <assert.h>

static long long elapsed_ms;
int boot_test_clock(clockid_t id, struct timespec *ts)
{
    assert(id == CLOCK_MONOTONIC);
    ts->tv_sec = elapsed_ms / 1000;
    ts->tv_nsec = (elapsed_ms % 1000) * 1000000;
    return 0;
}
int boot_test_stat(const char *path, struct stat *st)
{
    (void)st;
    assert(!strcmp(path, "/dev/sr0"));
    elapsed_ms += 300;
    errno = ENOENT;
    return -1;
}
DIR *boot_test_opendir(const char *path)
{
    assert(!strcmp(path, "/sys/class/block"));
    assert(elapsed_ms < MEDIA_WAIT_MS);
    elapsed_ms += 450;
    errno = ENOENT;
    return NULL;
}
int boot_test_sleep(useconds_t us)
{
    elapsed_ms += us / 1000;
    assert(elapsed_ms <= MEDIA_WAIT_MS);
    return 0;
}
static void check_elapsed(void)
{
    assert(elapsed_ms >= MEDIA_WAIT_MS && elapsed_ms < MEDIA_WAIT_MS + 450);
}
int main(void)
{
    atexit(check_elapsed);
    find_boot_media();
    return 0;
}
''')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn(b"could not find an ISO9660 device", result.stderr)

    def test_missing_blkid_clears_device_path(self):
        source = r'''
#define main cherry_boot_main
#define access boot_test_access
#include BOOT_SOURCE
#undef main
#undef access
#include <assert.h>

int boot_test_access(const char *path, int mode)
{
    (void)path;
    (void)mode;
    errno = ENOENT;
    return -1;
}

int main(void)
{
    char out[PATH_MAX];
    const char *specs[] = { "", "LABEL=missing", "UUID=missing", "missing" };
    for (size_t i = 0; i < sizeof(specs) / sizeof(specs[0]); ++i) {
        snprintf(opt_persist_spec, sizeof(opt_persist_spec), "%s", specs[i]);
        strcpy(out, "/dev/unrelated-disk");
        persist_device_path(out, sizeof(out), monotonic_ms() + 1000);
        assert(out[0] == '\0');
    }
    strcpy(opt_persist_spec, "/dev/vda");
    persist_device_path(out, sizeof(out), monotonic_ms() + 1000);
    assert(strcmp(out, "/dev/vda") == 0);
    persist_device_path(NULL, 0, monotonic_ms() + 1000);
    return 0;
}
'''
        result = self.run_boot_test(source)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
