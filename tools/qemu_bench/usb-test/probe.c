/* probe: init statico per bring-up GBOS su ThinkBook.
 * v2: carica i moduli vendor (modules.load via busybox modprobe) per
 * abilitare USB (gcc/phy/dwc3 Qualcomm), poi dump su /dev/sda2 (BOOTLOG).
 * Scrive: DT, cpuinfo, partizioni, moduli caricati, dmesg. Poi poweroff. */
#define _GNU_SOURCE
#include <dirent.h>
#include <fcntl.h>
#include <linux/reboot.h>
#include <sys/klog.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/utsname.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>

static int logfd = -1;

static void wlog(const char *s) {
    if (logfd >= 0) { write(logfd, s, strlen(s)); fsync(logfd); }
    write(1, s, strlen(s));   /* breadcrumb su console seriale (se presente) */
}

static void wlogf(const char *fmt, ...) {
    char buf[256];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    wlog(buf);
}

static void dumpfile(const char *path, const char *title) {
    char buf[16384];
    int fd = open(path, O_RDONLY);
    if (fd < 0) { wlog("\n===== "); wlog(title); wlog(" (non disponibile)\n"); return; }
    wlog("\n===== "); wlog(title); wlog(" =====\n");
    ssize_t n;
    while ((n = read(fd, buf, sizeof(buf))) > 0) {
        if (logfd >= 0) write(logfd, buf, n);
        write(1, buf, n);   /* anche su console seriale per il debug */
    }
    close(fd);
}

/* esegue un comando con stdout/stderr rediretti nel log */
static int run_cmd(const char *path, char *const argv[]) {
    wlog("\n$ ");
    for (char *const *a = argv; *a; a++) { wlog(*a); wlog(" "); }
    wlog("\n");
    fflush(NULL);
    pid_t pid = fork();
    if (pid == 0) {
        if (logfd >= 0) { dup2(logfd, 1); dup2(logfd, 2); }
        execv(path, argv);
        wlog("(exec fallita)\n");
        _exit(127);
    }
    int st = 0;
    waitpid(pid, &st, 0);
    wlogf("(exit %d)\n", WIFEXITED(st) ? WEXITSTATUS(st) : -1);
    return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

/* carica i moduli vendor nell'ordine modules.load (lista Google) */
static void load_modules(void) {
    struct utsname u;
    char path[192];
    if (uname(&u) != 0) { wlog("\n(uname fallita: niente moduli)\n"); return; }
    wlog("\n===== moduli vendor (modules.load) =====\nkernel: ");
    wlog(u.release);
    wlog("\n");
    snprintf(path, sizeof(path), "/lib/modules/%s/modules.load", u.release);
    FILE *f = fopen(path, "r");
    if (!f) { wlog("(modules.load assente: initrd senza moduli)\n"); return; }
    char line[128];
    while (fgets(line, sizeof(line), f)) {
        char *p = line;
        while (*p == ' ' || *p == '\t') p++;
        char *e = p + strlen(p);
        while (e > p && (e[-1] == '\n' || e[-1] == '\r' || e[-1] == ' ')) *--e = 0;
        if (*p == 0 || *p == '#') continue;
        /* strip eventuale .ko */
        e = p + strlen(p);
        if (e > p + 3 && strcmp(e - 3, ".ko") == 0) e[-3] = 0;
        char *argv[] = {"/bin/busybox", "modprobe", p, NULL};
        run_cmd("/bin/busybox", argv);
    }
    fclose(f);
}

static void dump_pstore(void) {
    mkdir("/sys/fs/pstore", 0755);
    if (mount("pstore", "/sys/fs/pstore", "pstore", 0, NULL) != 0) {
        wlog("\n(pstore non disponibile)\n");
        return;
    }
    DIR *d = opendir("/sys/fs/pstore");
    if (!d) { wlog("\n(pstore opendir fallito)\n"); return; }
    struct dirent *e;
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.') continue;
        char path[300];
        snprintf(path, sizeof(path), "/sys/fs/pstore/%s", e->d_name);
        dumpfile(path, e->d_name);
    }
    closedir(d);
}

int main(void) {
    mkdir("/proc", 0755); mkdir("/sys", 0755); mkdir("/dev", 0755); mkdir("/tmp", 0755);
    mount("proc", "/proc", "proc", 0, NULL);
    mount("sysfs", "/sys", "sysfs", 0, NULL);
    mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);

    logfd = open("/tmp/log.tmp", O_CREAT | O_WRONLY | O_TRUNC, 0644);

    wlog("=== GBOS bring-up probe v2 (mica kernel su ThinkBook) ===\n");

    /* 1. moduli vendor: gcc/phy/dwc3 -> USB su hardware reale */
    dumpfile("/proc/partitions", "partitions PRIMA dei modprobe");
    load_modules();
    dumpfile("/proc/modules", "moduli caricati");
    dumpfile("/proc/partitions", "partitions DOPO i modprobe");

    /* 2. attende che il kernel registri sda2 (dopo moduli: max 60 s) */
    int sda2_ok = 0;
    for (int i = 0; i < 60; i++) {
        mknod("/dev/sda2", S_IFBLK | 0600, makedev(8, 2));
        char pbuf[8192];
        int pf = open("/proc/partitions", O_RDONLY);
        ssize_t pn = (pf >= 0) ? read(pf, pbuf, sizeof(pbuf) - 1) : -1;
        if (pf >= 0) close(pf);
        if (pn > 0) {
            pbuf[pn] = 0;
            if (strstr(pbuf, " sda2\n") || strstr(pbuf, " sda2\t")) { sda2_ok = 1; break; }
        }
        sleep(1);
    }
    {
        char msg[64];
        snprintf(msg, sizeof(msg), "\nsda2 registrato dal kernel: %s\n",
                 sda2_ok ? "SI" : "NO (timeout 60s)");
        wlog(msg);
        struct stat st;
        if (stat("/dev/sda2", &st) == 0)
            wlogf("/dev/sda2: mode=%o major=%d minor=%d\n", st.st_mode,
                  major(st.st_rdev), minor(st.st_rdev));
        else
            wlogf("/dev/sda2: stat errno=%d\n", errno);
    }

    /* 3. dump diagnostici */
    dumpfile("/sys/firmware/devicetree/base/model", "DT model");
    dumpfile("/sys/firmware/devicetree/base/compatible", "DT compatible");
    dumpfile("/proc/cpuinfo", "cpuinfo");
    dumpfile("/proc/cmdline", "cmdline (verifica efi_pstore.pstore_disable=1)");
    dumpfile("/proc/partitions", "partitions");
    /* inventario hardware (Fase 1.6): PCI/USB + device senza driver */
    dumpfile("/sys/bus/pci/devices", "inventario PCI");
    dumpfile("/sys/bus/usb/devices", "inventario USB");
    {
        struct stat st;
        if (stat("/dev/tpm0", &st) == 0)
            wlog("\nATTENZIONE: /dev/tpm0 presente (FASE 0.2 violata)\n");
        else
            wlog("\nTPM: /dev/tpm0 assente (driver non caricati, FASE 0.2 OK)\n");
    }
    dumpfile("/sys/bus/usb/devices", " disposit USB (sysfs)");
    dumpfile("/proc/meminfo", "meminfo");
    dump_pstore();

    char *dmesg = malloc(4 << 20);
    if (dmesg) {
        long n = klogctl(3, dmesg, 4 << 20); /* READ_ALL */
        if (n > 0) {
            wlog("\n===== dmesg =====\n");
            write(logfd, dmesg, n);
        }
        free(dmesg);
    }
    fsync(logfd); close(logfd);

    /* 4. copia su BOOTLOG: monta /dev/sda2 (FAT32 leggibile da Windows).
     * FASE 0.9: file a DIMENSIONE FISSA (crash-safe): si alloca con
     * truncate a LOG_FIXED, si scrive l'header + i dati all'offset 0 e
     * NON si fa truncate finale -> il file resta grande e leggibile da
     * Windows anche se il kernel muore a meta' scrittura. */
    mkdir("/log", 0755);
    int mounted = mount("/dev/sda2", "/log", "vfat", 0, NULL) == 0;
    wlogf("mount vfat: %s errno=%d\n", mounted ? "OK" : "FAIL", errno);
    if (!mounted) {
        mounted = mount("/dev/sda2", "/log", "ext4", 0, NULL) == 0;
        wlogf("mount ext4: %s errno=%d\n", mounted ? "OK" : "FAIL", errno);
    }
    if (mounted) {
        const off_t LOG_FIXED = 16 * 1024 * 1024; /* 16 MiB fixed-size */
        char buf[65536];
        int in = open("/tmp/log.tmp", O_RDONLY);
        off_t datalen = (in >= 0) ? lseek(in, 0, SEEK_END) : 0;
        if (in >= 0) lseek(in, 0, SEEK_SET);
        int out = open("/log/gbos-probe.log", O_CREAT | O_WRONLY | O_TRUNC, 0644);
        if (out >= 0) {
            /* alloca a dimensione fissa PRIMA di scrivere: crash-safe */
            if (ftruncate(out, LOG_FIXED) != 0)
                wlogf("ftruncate fixed-size fallita errno=%d\n", errno);
            /* header di 64 byte: magic + datalen; i dati partono a offset 64 */
            char hdr[64];
            memset(hdr, 0, sizeof(hdr));
            memcpy(hdr, "GBOSPROBE1", 10);
            memcpy(hdr + 16, &datalen, sizeof(datalen));
            if (write(out, hdr, sizeof(hdr)) == sizeof(hdr)) {
                ssize_t dn;
                while ((dn = (in >= 0 ? read(in, buf, sizeof(buf)) : 0)) > 0) {
                    if (write(out, buf, dn) != dn) break;
                }
            }
            fsync(out);
        }
        if (in >= 0) close(in);
        if (out >= 0) close(out);
    } else {
        wlog("\n(mount /dev/sda2 fallito: log solo in RAM)\n");
    }
    sync();
    reboot(LINUX_REBOOT_CMD_POWER_OFF);
    for (;;) pause();
}
