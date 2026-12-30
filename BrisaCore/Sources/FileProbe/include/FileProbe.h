#pragma once
#include <stdint.h>
#include <dirent.h>

typedef struct {
    int64_t device, inode, bytes, allocated, modified, changed, links, owner;
    int directory, regular, offline, locked;
} BrisaStat;

int br_root(const char *path);
int br_child(int parent, const char *name);
int br_info(int fd, const char *name, BrisaStat *out);
DIR *br_stream(int fd);
const char *br_next(DIR *stream, int *error);
const char *br_name(DIR *stream, int *folder, int *other);
char *br_mounts(void);
int64_t br_used(const char *path);
int br_writable(int parent);
int br_rename(int from, const char *name, int to, const char *target);
