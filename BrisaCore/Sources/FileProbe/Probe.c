#ifdef __linux__
#define _GNU_SOURCE
#endif
#include "FileProbe.h"
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>
#include <stdlib.h>
#ifdef __APPLE__
#include <sys/xattr.h>
#include <sys/param.h>
#include <sys/mount.h>
#else
#include <mntent.h>
#endif

int br_child(int parent, const char *name) {
    return openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

// Every ancestor must be an actual directory. Never resolve a link silently.
int br_root(const char *path) {
    if (!path || path[0] != '/') { errno = EINVAL; return -1; }
    int fd = br_child(AT_FDCWD, "/");
    char *copy = strdup(path), *rest = copy;
    if (!copy) { if (fd >= 0) close(fd); return -1; }
    while (fd >= 0 && rest) {
        const char *name = strsep(&rest, "/");
        if (!name || !*name) continue;
        int next;
        if (!strcmp(name, ".") || !strcmp(name, "..")) { errno = EINVAL; next = -1; }
        else next = br_child(fd, name);
        int saved = errno;
        close(fd);
        errno = saved;
        fd = next;
    }
    free(copy);
    return fd;
}

static int64_t nanos(struct timespec ts) { return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec; }

int br_info(int fd, const char *name, BrisaStat *out) {
    struct stat s;
    if ((name ? fstatat(fd, name, &s, AT_SYMLINK_NOFOLLOW) : fstat(fd, &s)) != 0) return errno;
    out->device = s.st_dev;
    out->inode = s.st_ino;
    out->links = s.st_nlink;
    out->owner = s.st_uid;
    out->directory = S_ISDIR(s.st_mode);
    out->regular = S_ISREG(s.st_mode);
    out->bytes = s.st_size;
    out->allocated = s.st_blocks * 512LL;
    out->offline = 0;
    out->locked = 0;
#ifdef __APPLE__
    // Set by macOS on what it protects by itself, and by the person with "Locked" in the Finder.
    out->locked = !!(s.st_flags & (SF_RESTRICTED | SF_NOUNLINK | SF_IMMUTABLE | UF_IMMUTABLE));
    out->modified = nanos(s.st_mtimespec);
    out->changed = nanos(s.st_ctimespec);
#ifdef SF_DATALESS
    out->offline = !!(s.st_flags & SF_DATALESS);
#endif
#else
    out->modified = nanos(s.st_mtim);
    out->changed = nanos(s.st_ctim);
#endif
    return 0;
}

DIR *br_stream(int fd) {
    int copy = dup(fd);
    if (copy < 0) return NULL;
    DIR *stream = fdopendir(copy);
    if (!stream) close(copy);
    return stream;
}

const char *br_next(DIR *stream, int *error) {
    errno = 0;
    struct dirent *entry;
    while ((entry = readdir(stream))) {
        if (strcmp(entry->d_name, ".") && strcmp(entry->d_name, "..")) return entry->d_name;
    }
    *error = errno;
    return NULL;
}

// The folder already says what each name is, so looking for a name asks nothing about the others.
const char *br_name(DIR *stream, int *folder, int *other) {
    struct dirent *entry;
    while ((entry = readdir(stream))) {
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
        int type = entry->d_type;
        if (type == DT_UNKNOWN) {
            struct stat s;
            if (fstatat(dirfd(stream), entry->d_name, &s, AT_SYMLINK_NOFOLLOW) != 0) continue;
            type = S_ISDIR(s.st_mode) ? DT_DIR : S_ISREG(s.st_mode) ? DT_REG : S_ISLNK(s.st_mode) ? DT_LNK : DT_SOCK;
        }
        *folder = type == DT_DIR;
        *other = type != DT_DIR && type != DT_REG && type != DT_LNK;
        return entry->d_name;
    }
    return NULL;
}

// The last time somebody opened a file, as macOS writes it beside the file. Zero when it does not say.
int64_t br_used(const char *path) {
#ifdef __APPLE__
    int64_t stamp[2];
    if (getxattr(path, "com.apple.lastuseddate#PS", stamp, sizeof stamp, 0, XATTR_NOFOLLOW) == sizeof stamp) return stamp[0];
#endif
    return 0;
}

// Each place where a disk appears, after an 'r' when it is on the network and an 'l' when it is on this machine. Every
// name ends in zero and so does the list. It comes from what the kernel already knows, so a server that does not answer
// is not asked. The caller frees it.
char *br_mounts(void) {
    size_t used = 0, room = 4096;
    char *list = malloc(room);
    if (!list) return NULL;
#ifdef __APPLE__
    int count = getfsstat(NULL, 0, MNT_NOWAIT);
    struct statfs *all = count > 0 ? calloc(count + 8, sizeof *all) : NULL;
    if (all) count = getfsstat(all, (count + 8) * (int)sizeof *all, MNT_NOWAIT);
    for (int i = 0; all && i < count; i++) {
        const char *path = all[i].f_mntonname;
        char kind = all[i].f_flags & MNT_LOCAL ? 'l' : 'r';
#else
    FILE *all = setmntent("/proc/self/mounts", "r");
    struct mntent *entry;
    while (all && (entry = getmntent(all))) {
        const char *path = entry->mnt_dir, *type = entry->mnt_type;
        char kind = !strncmp(type, "nfs", 3) || !strncmp(type, "fuse", 4) || !strncmp(type, "smb", 3)
            || !strcmp(type, "cifs") || !strcmp(type, "9p") ? 'r' : 'l';
#endif
        size_t size = strlen(path) + 2;
        if (used + size + 1 > room) {
            char *more = realloc(list, room = (used + size + 1) * 2);
            if (!more) break;
            list = more;
        }
        list[used] = kind;
        memcpy(list + used + 1, path, size - 1);
        used += size;
    }
#ifdef __APPLE__
    free(all);
#else
    if (all) endmntent(all);
#endif
    list[used] = 0;
    return list;
}

// Taking something out of a folder only asks for permission on the folder. A read-only file goes like any other.
int br_writable(int parent) { return !faccessat(parent, ".", W_OK | X_OK, 0); }

// Never replaces an existing destination, even if it appears between the check and the rename.
int br_rename(int from, const char *name, int to, const char *target) {
#ifdef __APPLE__
    return renameatx_np(from, name, to, target, RENAME_EXCL) ? errno : 0;
#else
    return renameat2(from, name, to, target, RENAME_NOREPLACE) ? errno : 0;
#endif
}
