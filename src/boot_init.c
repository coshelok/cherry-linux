#define _GNU_SOURCE

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <linux/loop.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/types.h>
#include <sys/vfs.h>
#include <sys/wait.h>
#include <sys/xattr.h>
#include <linux/magic.h>
#include <unistd.h>
#include <time.h>

#define MEDIA_WAIT_MS 10000
#define OVERLAY_SIZE "50%"
#define CMDLINE_MAX 4096
#define PERSIST_MNT "/run/cherry/persist"
#define LIVE_CONF "/run/cherry/live.conf"

/* Parsed kernel command line options. */
static int opt_debug;
static int opt_persist;
static char opt_persist_spec[256];
static char system_uuid[37];
static char system_slot;

/* Set when a persistence store was successfully mounted. */
static int persist_active;

static char rootfs_loop_path[PATH_MAX];
static int rootfs_loop_fd = -1;
static int attach_readonly_loop(const char *image, char *path, size_t path_size);
static long long monotonic_ms(void);

static void sleep_before_retry(long long deadline, int interval_ms)
{
    long long remaining = deadline - monotonic_ms();
    if (remaining > 0)
        usleep((useconds_t)(remaining < interval_ms ? remaining : interval_ms) * 1000);
}

static void log_msg(const char *level, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fprintf(stdout, "[BOOT][%s] ", level);
    vfprintf(stdout, fmt, ap);
    fputc('\n', stdout);
    fflush(stdout);
    va_end(ap);
}

static void debug_msg(const char *fmt, ...)
{
    va_list ap;

    if (!opt_debug)
        return;

    va_start(ap, fmt);
    fprintf(stdout, "[BOOT][DEBUG] ");
    vfprintf(stdout, fmt, ap);
    fputc('\n', stdout);
    fflush(stdout);
    va_end(ap);
}

static _Noreturn void fatal(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, "[BOOT][FATAL] ");
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    fflush(stderr);
    va_end(ap);

    /* A failed boot must leave diagnostics accessible, even without rootfs. */
    if (getpid() != 1)
        exit(EXIT_FAILURE);
    for (;;) {
        fprintf(stderr, "[BOOT] Emergency shell; exit to reopen it. Use busybox reboot -f to restart.\n");
        pid_t pid = fork();
        if (pid == 0) {
            setsid();
            int fd = open("/dev/console", O_RDWR);
            if (fd >= 0) {
                ioctl(fd, TIOCSCTTY, 1);
                dup2(fd, 0); dup2(fd, 1); dup2(fd, 2);
                if (fd > 2) close(fd);
            }
            setenv("PATH", "/bin:/usr/bin:/sbin:/usr/sbin", 1);
            execl("/bin/busybox", "busybox", "sh", "-i", (char *)NULL);
            execl("/usr/bin/busybox", "busybox", "sh", "-i", (char *)NULL);
            _exit(127);
        }
        if (pid > 0)
            while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
        sleep(1);
    }
}

static void mkdir_required(const char *path, mode_t mode)
{
    if (mkdir(path, mode) == 0 || errno == EEXIST)
        return;
    fatal("mkdir %s: %s", path, strerror(errno));
}

static void mknod_if_missing(const char *path, mode_t mode,
                             unsigned int major_num, unsigned int minor_num)
{
    if (mknod(path, mode, makedev(major_num, minor_num)) == 0)
        return;
    if (errno == EEXIST)
        return;
    fatal("mknod %s: %s", path, strerror(errno));
}

static void mount_required(const char *source, const char *target,
                           const char *fstype, unsigned long flags,
                           const char *data)
{
    if (mount(source, target, fstype, flags, data) == 0)
        return;
    fatal("mount %s on %s (%s): %s", source, target,
          fstype ? fstype : "auto", strerror(errno));
}

static void redirect_console(void)
{
    int fd = open("/dev/console", O_RDWR | O_CLOEXEC);
    if (fd < 0)
        fatal("open /dev/console: %s", strerror(errno));

    if (dup2(fd, STDIN_FILENO) < 0 ||
        dup2(fd, STDOUT_FILENO) < 0 ||
        dup2(fd, STDERR_FILENO) < 0) {
        fatal("dup2 /dev/console: %s", strerror(errno));
    }

    if (fd > STDERR_FILENO)
        close(fd);
}

static int is_media_candidate(const char *name)
{
    return strncmp(name, "sr", 2) == 0 ||
           strncmp(name, "sd", 2) == 0 ||
           strncmp(name, "vd", 2) == 0 ||
           strncmp(name, "xvd", 3) == 0 ||
           strncmp(name, "nvme", 4) == 0 ||
           strncmp(name, "mmcblk", 6) == 0;
}

static int try_mount_iso(const char *dev)
{
    struct stat st;

    if (stat(dev, &st) < 0) {
        debug_msg("stat %s failed: %s", dev, strerror(errno));
        return -1;
    }

    if (!S_ISBLK(st.st_mode)) {
        debug_msg("%s exists but is not a block device", dev);
        return -1;
    }

    debug_msg("Trying ISO9660 mount on %s", dev);

    (void)umount2("/run/cherry/bootmnt", MNT_DETACH);

    /* Mount through a read-only loop instead of claiming the whole USB disk.
     * The original block fd stays non-exclusive, so its persistence partition
     * can be mounted while rootfs.sfs still holds the ISO filesystem open. */
    char loop_path[64];
    int loop_fd = attach_readonly_loop(dev, loop_path, sizeof(loop_path));
    if (loop_fd < 0) {
        debug_msg("attach boot media %s failed: %s", dev, strerror(errno));
        return -1;
    }
    int result = mount(loop_path, "/run/cherry/bootmnt", "iso9660",
                       MS_RDONLY | MS_NODEV | MS_NOSUID | MS_NOEXEC, NULL);
    int saved_errno = errno;
    close(loop_fd); /* AUTOCLEAR releases failed probes; mounts hold successful ones. */
    if (result < 0) {
        debug_msg("mount %s failed: %s", dev, strerror(saved_errno));
        return -1;
    }

    debug_msg("ISO9660 mounted from %s", dev);

    if (access("/run/cherry/bootmnt/boot/rootfs.sfs", R_OK) == 0) {
        log_msg("INFO", "Boot media found on %s", dev);
        return 0;
    }

    debug_msg("%s mounted, but /boot/rootfs.sfs is missing", dev);

    (void)umount2("/run/cherry/bootmnt", MNT_DETACH);
    return -1;
}

static void find_boot_media(void)
{
    long long deadline = monotonic_ms() + MEDIA_WAIT_MS;
    if (try_mount_iso("/dev/sr0") == 0)
        return;

    log_msg("INFO", "Scanning block devices for Cherry Linux ISO...");

    while (monotonic_ms() < deadline) {
        DIR *dir = opendir("/sys/class/block");

        if (!dir) {
            debug_msg("cannot open /sys/class/block: %s", strerror(errno));
        } else {
            struct dirent *entry;

            while (monotonic_ms() < deadline && (entry = readdir(dir)) != NULL) {
                if (entry->d_name[0] == '.' ||
                    !is_media_candidate(entry->d_name))
                    continue;

                char dev[PATH_MAX];
                int n = snprintf(dev, sizeof(dev),
                                 "/dev/%s", entry->d_name);

                if (n < 0 || (size_t)n >= sizeof(dev))
                    continue;

                debug_msg("block device candidate: %s", entry->d_name);

                if (try_mount_iso(dev) == 0) {
                    closedir(dir);
                    return;
                }
            }

            closedir(dir);
        }

        sleep_before_retry(deadline, 200);
    }

    fatal("could not find an ISO9660 device containing /boot/rootfs.sfs");
}

static void parse_cmdline(void)
{
    char buf[CMDLINE_MAX];
    ssize_t n;
    int fd = open("/proc/cmdline", O_RDONLY | O_CLOEXEC);

    if (fd < 0) {
        log_msg("WARN", "cannot read /proc/cmdline: %s", strerror(errno));
        return;
    }

    n = read(fd, buf, sizeof(buf) - 1);
    close(fd);

    if (n <= 0) {
        log_msg("WARN", "empty kernel command line");
        return;
    }

    buf[n] = '\0';

    char *save = NULL;
    for (char *tok = strtok_r(buf, " \t\r\n", &save); tok;
         tok = strtok_r(NULL, " \t\r\n", &save)) {
        if (strcmp(tok, "persistent") == 0 ||
            strcmp(tok, "cherry.persist") == 0 ||
            strcmp(tok, "persist") == 0) {
            opt_persist = 1;
        } else if (strncmp(tok, "cherry.persist=", 15) == 0) {
            opt_persist = 1;
            snprintf(opt_persist_spec, sizeof(opt_persist_spec),
                     "%s", tok + 15);
        } else if (strncmp(tok, "cherry.system=", 14) == 0) {
            const char *uuid = tok + 14;
            if (strlen(uuid) != 36 || strspn(uuid, "0123456789abcdef-") != 36)
                fatal("invalid system UUID");
            memcpy(system_uuid, uuid, sizeof(system_uuid));
        } else if (strncmp(tok, "cherry.slot=", 12) == 0) {
            if (strcmp(tok + 12, "A") && strcmp(tok + 12, "B"))
                fatal("invalid system slot");
            system_slot = tok[12];
        } else if (strcmp(tok, "cherry.debug") == 0) {
            opt_debug = 1;
        }
    }
}

static long long monotonic_ms(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) < 0)
        fatal("read monotonic clock: %s", strerror(errno));
    return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* Capture complete output within the discovery deadline. Never wait indefinitely
 * for a probe stuck in device I/O; PID 1 can reap it later if SIGKILL is deferred. */
static int run_capture(char *const argv[], char *out, size_t outsz, long long deadline)
{
    int pipefd[2];
    if (!outsz) { errno = EINVAL; return -1; }
    out[0] = '\0';
    if (pipe2(pipefd, O_CLOEXEC | O_NONBLOCK) < 0) return -1;
    pid_t pid = fork();
    if (pid < 0) { close(pipefd[0]); close(pipefd[1]); return -1; }
    if (pid == 0) {
        setsid();
        close(pipefd[0]);
        if (fcntl(pipefd[1], F_SETFL, 0) < 0 || dup2(pipefd[1], STDOUT_FILENO) < 0)
            _exit(127);
        close(pipefd[1]);
        execv(argv[0], argv);
        _exit(127);
    }
    close(pipefd[1]);
    size_t total = 0;
    int status = 0, exited = 0, eof = 0, error = 0;
    for (;;) {
        if (!eof) {
            /* Read one extra byte to detect truncation rather than selecting
             * a device from an incomplete list of possible duplicate labels. */
            char buf[4096];
            ssize_t n = read(pipefd[0], buf, sizeof(buf));
            if (n > 0) {
                if ((size_t)n >= outsz - total) { error = EOVERFLOW; break; }
                memcpy(out + total, buf, (size_t)n);
                total += (size_t)n;
            } else if (n == 0) eof = 1;
            else if (errno != EAGAIN && errno != EINTR) { error = errno; break; }
        }
        if (!exited) {
            pid_t waited = waitpid(pid, &status, WNOHANG);
            if (waited == pid) exited = 1;
            else if (waited < 0 && errno != EINTR) { error = errno; break; }
        }
        if (exited && eof) break;
        long long remaining = deadline - monotonic_ms();
        if (remaining <= 0) { error = ETIMEDOUT; break; }
        struct pollfd pollfd = { .fd = eof ? -1 : pipefd[0], .events = POLLIN };
        if (poll(&pollfd, 1, remaining > 50 ? 50 : (int)remaining) < 0 && errno != EINTR) {
            error = errno; break;
        }
    }
    close(pipefd[0]);
    if (!exited) {
        kill(-pid, SIGKILL);
        kill(pid, SIGKILL);
        (void)waitpid(pid, NULL, WNOHANG);
    }
    if (!error && (!WIFEXITED(status) || WEXITSTATUS(status) != 0 || !total)) error = EIO;
    out[error ? 0 : total] = '\0';
    if (error) { errno = error; return -1; }
    return 0;
}

/* Select only a unique match. Never let enumeration order choose where to write. */
static int select_blkid_device(char *buf, const char *field, const char *value,
                               char *out, size_t outsz)
{
    if (!outsz) { errno = EINVAL; return -1; }
    out[0] = '\0';
    char needle[sizeof(opt_persist_spec) + 16];
    if (snprintf(needle, sizeof(needle), " %s=\"%s\"", field, value) >= (int)sizeof(needle)) {
        errno = ENAMETOOLONG; return -1;
    }
    char *save = NULL;
    for (char *line = strtok_r(buf, "\n", &save); line;
         line = strtok_r(NULL, "\n", &save)) {
        char *colon = strchr(line, ':');
        if (!colon) continue;
        *colon = '\0';
        if (strncmp(line, "/dev/", 5) || !strstr(colon + 1, needle)) continue;
        if (out[0] && strcmp(out, line)) {
            out[0] = '\0'; errno = ENOTUNIQ; return -1;
        }
        if (snprintf(out, outsz, "%s", line) >= (int)outsz) {
            out[0] = '\0'; errno = ENAMETOOLONG; return -1;
        }
    }
    if (!out[0]) { errno = ENOENT; return -1; }
    return 0;
}

/* There is no udev/mdev in early boot: use devtmpfs nodes, not /dev/disk links. */
static int find_blkid(const char *field, const char *value,
                      char *out, size_t outsz, long long deadline)
{
    char buf[32768];
    if (access("/bin/busybox", X_OK) != 0) return -1;
    char *const argv[] = { (char *)"/bin/busybox", (char *)"blkid", NULL };
    if (run_capture(argv, buf, sizeof(buf), deadline) < 0) return -1;
    return select_blkid_device(buf, field, value, out, outsz);
}

static int persist_device_path(char *out, size_t outsz, long long deadline)
{
    const char *spec = opt_persist_spec;
    if (!outsz) { errno = EINVAL; return -1; }
    out[0] = '\0';
    if (!spec[0]) return find_blkid("LABEL", "cherry-persist", out, outsz, deadline);
    if (!strncmp(spec, "/dev/", 5)) {
        if (snprintf(out, outsz, "%s", spec) >= (int)outsz) {
            out[0] = '\0'; errno = ENAMETOOLONG; return -1;
        }
        return 0;
    }
    if (!strncmp(spec, "UUID=", 5)) return find_blkid("UUID", spec + 5, out, outsz, deadline);
    if (!strncmp(spec, "LABEL=", 6)) spec += 6;
    return find_blkid("LABEL", spec, out, outsz, deadline);
}

static int mount_persist_store(const char *dev)
{
    static const char *const fstypes[] = {
        "ext4", "ext3", "ext2", "f2fs", "xfs", "btrfs", "vfat", NULL
    };

    for (size_t i = 0; fstypes[i] != NULL; ++i) {
        if (mount(dev, PERSIST_MNT, fstypes[i],
                  MS_NOSUID | MS_NODEV, NULL) == 0)
            return 0;
    }

    return -1;
}

/*
 * OverlayFS needs extended attribute support on the upper layer. Probe the
 * mounted store with a user xattr: filesystems such as vfat/exfat mount
 * fine but cannot serve as a persistence store.
 */
static int persist_supports_xattrs(void)
{
    char path[] = PERSIST_MNT "/.cherry-xattr-probe.XXXXXX";
    static const char value[] = "1";
    int ok = 0;
    int fd = mkostemp(path, O_CLOEXEC);

    if (fd < 0) {
        debug_msg("xattr probe: cannot create %s: %s", path, strerror(errno));
        return 0;
    }

    if (fsetxattr(fd, "user.cherry.probe", value, sizeof(value) - 1, 0) == 0)
        ok = 1;
    else
        debug_msg("xattr probe: setxattr failed: %s", strerror(errno));

    close(fd);
    (void)unlink(path);
    return ok;
}

static int persist_directory(const char *path)
{
    struct stat st;
    if (mkdir(path, 0755) < 0 && errno != EEXIST)
        return -1;
    if (lstat(path, &st) < 0 || !S_ISDIR(st.st_mode)) {
        errno = ENOTDIR;
        return -1;
    }
    return 0;
}

static void mount_persistence(void)
{
    if (!opt_persist) {
        debug_msg("persistence not requested");
        return;
    }

    char dev[PATH_MAX] = {0};
    struct stat st;

    /* Include probe time, not just sleep intervals, in the discovery budget. */
    long long deadline = monotonic_ms() + MEDIA_WAIT_MS;
    while (monotonic_ms() < deadline) {
        if (persist_device_path(dev, sizeof(dev), deadline) < 0) {
            if (errno == ENOTUNIQ) {
                log_msg("WARN", "ambiguous persistence label/UUID; use a unique UUID; continuing in RAM");
                return;
            }
            if (errno == ETIMEDOUT || errno == EOVERFLOW) {
                log_msg("WARN", "persistence probe failed: %s; continuing in RAM", strerror(errno));
                return;
            }
        }
        if (dev[0] && stat(dev, &st) == 0 && S_ISBLK(st.st_mode)) break;
        dev[0] = '\0';
        sleep_before_retry(deadline, 500);
    }

    if (dev[0] == '\0') {
        log_msg("WARN", "persistence store not found; continuing with volatile overlay");
        return;
    }

    if (stat(dev, &st) < 0) {
        log_msg("WARN", "persistence device %s not found: %s",
                dev, strerror(errno));
        return;
    }

    mkdir_required(PERSIST_MNT, 0755);

    if (mount_persist_store(dev) < 0) {
        log_msg("WARN", "cannot mount persistence store %s: %s",
                dev, strerror(errno));
        return;
    }

    if (!persist_supports_xattrs()) {
        log_msg("WARN",
                "persistence store %s cannot host the OverlayFS upper layer "
                "(extended attributes required; use ext4/xfs/btrfs/f2fs)", dev);
        log_msg("WARN", "continuing with a volatile overlay");
        (void)umount2(PERSIST_MNT, MNT_DETACH);
        return;
    }

    if (persist_directory(PERSIST_MNT "/upper") < 0) {
        log_msg("WARN", "cannot create upper dir: %s", strerror(errno));
        (void)umount2(PERSIST_MNT, MNT_DETACH);
        return;
    }
    if (persist_directory(PERSIST_MNT "/work") < 0) {
        log_msg("WARN", "cannot create work dir: %s", strerror(errno));
        (void)umount2(PERSIST_MNT, MNT_DETACH);
        return;
    }

    persist_active = 1;
    log_msg("INFO", "Persistence enabled on %s", dev);
}

/* Return an open fd: AUTOCLEAR must not run before the caller mounts the loop. */
static int attach_readonly_loop(const char *image, char *path, size_t path_size)
{
    int image_fd = open(image, O_RDONLY | O_CLOEXEC);
    if (image_fd < 0) return -1;
    int loop_fd = -1;
    int ctl = open("/dev/loop-control", O_RDWR | O_CLOEXEC);
    if (ctl < 0) {
        mknod_if_missing("/dev/loop-control", S_IFCHR | 0600, 10, 237);
        ctl = open("/dev/loop-control", O_RDWR | O_CLOEXEC);
    }
    if (ctl < 0) goto fail;

    int index = ioctl(ctl, LOOP_CTL_GET_FREE);
    if (index < 0) goto fail;
    int n = snprintf(path, path_size, "/dev/loop%d", index);
    if (n < 0 || (size_t)n >= path_size) { errno = ENAMETOOLONG; goto fail; }

    struct stat loop_st;
    if (stat(path, &loop_st) < 0)
        mknod_if_missing(path, S_IFBLK | 0600, 7, (unsigned int)index);
    loop_fd = open(path, O_RDONLY | O_CLOEXEC);
    if (loop_fd < 0) goto fail;
    struct loop_config config = { .fd = (unsigned int)image_fd };
    config.info.lo_flags = LO_FLAGS_READ_ONLY | LO_FLAGS_AUTOCLEAR;
    if (ioctl(loop_fd, LOOP_CONFIGURE, &config) < 0) goto fail;

    close(image_fd);
    close(ctl);
    return loop_fd;

fail:;
    int saved_errno = errno;
    if (loop_fd >= 0) close(loop_fd);
    if (ctl >= 0) close(ctl);
    close(image_fd);
    errno = saved_errno;
    return -1;
}

static void attach_rootfs_loop(const char *image)
{
    rootfs_loop_fd = attach_readonly_loop(image, rootfs_loop_path, sizeof(rootfs_loop_path));
    if (rootfs_loop_fd < 0) fatal("attach rootfs %s: %s", image, strerror(errno));
    log_msg("INFO", "Attached %s to %s", image, rootfs_loop_path);
}

static void attach_installed_root(void)
{
    char device[PATH_MAX], image[PATH_MAX];
    if (!system_uuid[0] || !system_slot)
        fatal("missing system UUID or slot");
    long long deadline = monotonic_ms() + MEDIA_WAIT_MS;
    while (find_blkid("UUID", system_uuid, device, sizeof(device), deadline) < 0) {
        if (errno == ENOTUNIQ || monotonic_ms() >= deadline)
            fatal("cannot identify installed system %s: %s", system_uuid, strerror(errno));
        sleep_before_retry(deadline, 200);
    }
    mkdir_required("/run/cherry/system", 0755);
    mount_required(device, "/run/cherry/system", "ext4",
                   MS_RDONLY | MS_NOSUID | MS_NODEV | MS_NOEXEC, NULL);
    snprintf(image, sizeof(image), "/run/cherry/system/cherry/%c/rootfs.sfs", system_slot);
    attach_rootfs_loop(image);
    int fd = open("/run/cherry/slot", O_CREAT | O_WRONLY | O_CLOEXEC, 0644);
    if (fd < 0 || dprintf(fd, "%c\n", system_slot) < 0 || close(fd) < 0)
        fatal("cannot record system slot");
}

static void build_overlay_root(void)
{
    char upperdir[PATH_MAX];
    char workdir[PATH_MAX];
    char options[PATH_MAX * 2 + 64];

    mkdir_required("/new_root", 0755);
    mkdir_required("/run/cherry/airootfs", 0755);

    mount_required(rootfs_loop_path, "/run/cherry/airootfs",
                   "squashfs", MS_RDONLY, NULL);
    close(rootfs_loop_fd);
    rootfs_loop_fd = -1;

    /* The SquashFS image is attached to the loop device now; the ISO mount
       is no longer needed and must not leak into the final root. */
    if (umount2("/run/cherry/bootmnt", MNT_DETACH) < 0)
        debug_msg("umount boot media: %s", strerror(errno));
    else
        debug_msg("unmounted boot media");

    if (persist_active) {
        snprintf(upperdir, sizeof(upperdir), "%s/upper", PERSIST_MNT);
        snprintf(workdir, sizeof(workdir), "%s/work", PERSIST_MNT);
        log_msg("INFO", "Using persistent overlay upper directory");
    } else {
        mkdir_required("/run/cherry/cowspace", 0755);
        mount_required("tmpfs", "/run/cherry/cowspace", "tmpfs", 0,
                       "size=" OVERLAY_SIZE ",mode=0755");
        mkdir_required("/run/cherry/cowspace/upper", 0755);
        mkdir_required("/run/cherry/cowspace/work", 0755);
        snprintf(upperdir, sizeof(upperdir),
                 "/run/cherry/cowspace/upper");
        snprintf(workdir, sizeof(workdir), "/run/cherry/cowspace/work");
    }

    snprintf(options, sizeof(options),
             "lowerdir=/run/cherry/airootfs,upperdir=%s,workdir=%s",
             upperdir, workdir);

    if (mount("overlay", "/new_root", "overlay", 0, options) < 0) {
        if (!persist_active)
            fatal("mount volatile overlay: %s", strerror(errno));
        log_msg("WARN", "persistent overlay failed: %s; continuing with volatile overlay", strerror(errno));
        persist_active = 0;
        umount2(PERSIST_MNT, 0);
        mkdir_required("/run/cherry/cowspace", 0755);
        mount_required("tmpfs", "/run/cherry/cowspace", "tmpfs", 0,
                       "size=" OVERLAY_SIZE ",mode=0755");
        mkdir_required("/run/cherry/cowspace/upper", 0755);
        mkdir_required("/run/cherry/cowspace/work", 0755);
        mount_required("overlay", "/new_root", "overlay", 0,
                       "lowerdir=/run/cherry/airootfs,upperdir=/run/cherry/cowspace/upper,workdir=/run/cherry/cowspace/work");
    }

    log_msg("INFO", "Overlay root is ready (%s upper)",
            persist_active ? "persistent" : "tmpfs");
}

static void write_live_config(void)
{
    const char *active = persist_active ? "1" : "0";
    const char *requested = opt_persist ? "1" : "0";
    /* The kernel passes unrecognised NAME=value options to PID 1. Publish
     * the actual mount result to both runtime init and file-based clients. */
    if (setenv("CHERRY_LIVE", "1", 1) < 0 ||
        setenv("CHERRY_PERSIST", active, 1) < 0 ||
        setenv("CHERRY_PERSIST_REQUESTED", requested, 1) < 0)
        fatal("cannot export live state: %s", strerror(errno));

    int fd = open(LIVE_CONF, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);

    if (fd < 0) {
        log_msg("WARN", "cannot write %s: %s", LIVE_CONF, strerror(errno));
        return;
    }

    if (dprintf(fd,
            "# Generated by Cherry Linux boot init\n"
            "CHERRY_LIVE=1\nCHERRY_PERSIST=%s\nCHERRY_PERSIST_REQUESTED=%s\n",
            active, requested) < 0)
        log_msg("WARN", "cannot write %s: %s", LIVE_CONF, strerror(errno));
    if (close(fd) < 0)
        log_msg("WARN", "cannot close %s: %s", LIVE_CONF, strerror(errno));
}

static void move_mount_tree(const char *old_path, const char *new_path)
{
    if (mount(old_path, new_path, NULL, MS_MOVE, NULL) < 0)
        fatal("move mount %s -> %s: %s", old_path, new_path, strerror(errno));
}

static int is_initial_rootfs_fd(int fd)
{
    struct statfs stfs;
    if (fstatfs(fd, &stfs) < 0)
        return 0;

    return stfs.f_type == TMPFS_MAGIC || stfs.f_type == RAMFS_MAGIC;
}

static void remove_initial_root(int fd)
{
    DIR *dir = fdopendir(fd);
    if (!dir) {
        close(fd);
        return;
    }

    int root_fd = dirfd(dir);
    struct stat root_st;
    if (fstat(root_fd, &root_st) < 0) {
        closedir(dir);
        return;
    }

    for (;;) {
        struct dirent *entry;
        errno = 0;
        entry = readdir(dir);
        if (!entry)
            break;

        if (entry->d_name[0] == '.' &&
            (entry->d_name[1] == '\0' ||
             (entry->d_name[1] == '.' && entry->d_name[2] == '\0')))
            continue;

        struct stat st;
        if (fstatat(root_fd, entry->d_name, &st, AT_SYMLINK_NOFOLLOW) < 0)
            continue;

        /* Never descend into mounted filesystems. */
        if (st.st_dev != root_st.st_dev)
            continue;

        if (S_ISDIR(st.st_mode)) {
            int child_fd = openat(root_fd, entry->d_name,
                                  O_RDONLY | O_DIRECTORY | O_CLOEXEC);
            if (child_fd >= 0) {
                remove_initial_root(child_fd);
            }
            (void)unlinkat(root_fd, entry->d_name, AT_REMOVEDIR);
        } else {
            (void)unlinkat(root_fd, entry->d_name, 0);
        }
    }

    closedir(dir);
}

static void switch_root(void)
{
    mkdir_required("/new_root/dev", 0755);
    mkdir_required("/new_root/proc", 0555);
    mkdir_required("/new_root/sys", 0555);
    mkdir_required("/new_root/run", 0755);

    /* /run carries Cherry's runtime mount tree into the final root. */
    move_mount_tree("/dev", "/new_root/dev");
    move_mount_tree("/proc", "/new_root/proc");
    move_mount_tree("/sys", "/new_root/sys");
    move_mount_tree("/run", "/new_root/run");

    int old_root_fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (old_root_fd < 0)
        fatal("open initial root: %s", strerror(errno));

    if (chdir("/new_root") < 0)
        fatal("chdir /new_root: %s", strerror(errno));

    if (mount(".", "/", NULL, MS_MOVE, NULL) < 0)
        fatal("move new root over initramfs root: %s", strerror(errno));

    if (chroot(".") < 0)
        fatal("chroot new root: %s", strerror(errno));

    if (chdir("/") < 0)
        fatal("chdir /: %s", strerror(errno));

    log_msg("INFO", "Switched to Cherry Linux rootfs");

    if (is_initial_rootfs_fd(old_root_fd)) {
        log_msg("INFO", "Releasing initial initramfs root");
        remove_initial_root(old_root_fd);
    } else {
        close(old_root_fd);
        log_msg("WARN", "Initial root is not tmpfs/ramfs; left untouched");
    }
}

static void exec_runtime_init(void)
{
    char *const argv[] = { "init", NULL };

    log_msg("INFO", "Transferring control to /sbin/init");
    execv("/sbin/init", argv);

    fatal("cannot execute /sbin/init: %s", strerror(errno));
}

int main(void)
{
    if (getpid() != 1) {
        fprintf(stderr, "Cherry boot init must run as PID 1\n");
        return EXIT_FAILURE;
    }

    log_msg("INFO", "Starting Cherry Linux bootstrap...");

    const char *dirs[] = {
        "/proc", "/sys", "/dev", "/run", "/mnt", "/tmp",
        "/new_root"
    };

    for (size_t i = 0; i < sizeof(dirs) / sizeof(dirs[0]); ++i)
        mkdir_required(dirs[i], 0755);

    unsigned long sys_flags = MS_NOSUID | MS_NODEV | MS_NOEXEC;
    mount_required("proc", "/proc", "proc", sys_flags, NULL);
    mount_required("sysfs", "/sys", "sysfs", sys_flags, NULL);
    mount_required("devtmpfs", "/dev", "devtmpfs", MS_NOSUID, NULL);

    /* devtmpfs replaces the initramfs /dev directory contents, so /dev/pts
       must be created after devtmpfs is mounted. */
    mkdir_required("/dev/pts", 0755);
    mount_required("devpts", "/dev/pts", "devpts", 0,
                   "mode=0620,ptmxmode=0666");
    mount_required("tmpfs", "/run", "tmpfs", 0, "mode=0755,size=10%");

    mkdir_required("/run/cherry", 0755);
    mkdir_required("/run/cherry/bootmnt", 0755);

    parse_cmdline();

    mknod_if_missing("/dev/console", S_IFCHR | 0600, 5, 1);
    mknod_if_missing("/dev/tty",     S_IFCHR | 0666, 5, 0);
    mknod_if_missing("/dev/tty0",    S_IFCHR | 0620, 4, 0);
    mknod_if_missing("/dev/tty1",    S_IFCHR | 0620, 4, 1);
    mknod_if_missing("/dev/tty2",    S_IFCHR | 0620, 4, 2);
    mknod_if_missing("/dev/ttyS0",   S_IFCHR | 0620, 4, 64);
    mknod_if_missing("/dev/null",    S_IFCHR | 0666, 1, 3);
    mknod_if_missing("/dev/zero",    S_IFCHR | 0666, 1, 5);
    mknod_if_missing("/dev/random",  S_IFCHR | 0666, 1, 8);
    mknod_if_missing("/dev/urandom", S_IFCHR | 0666, 1, 9);

    redirect_console();

    /* A disk bootloader may supply the SquashFS inside the initramfs. */
    if (system_uuid[0] || system_slot) {
        attach_installed_root();
    } else if (access("/rootfs.sfs", F_OK) == 0) {
        attach_rootfs_loop("/rootfs.sfs");
    } else {
        find_boot_media();
        attach_rootfs_loop("/run/cherry/bootmnt/boot/rootfs.sfs");
    }
    mount_persistence();
    build_overlay_root();
    write_live_config();
    switch_root();
    exec_runtime_init();

    return 0;
}
