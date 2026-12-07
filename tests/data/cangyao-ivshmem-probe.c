/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define IVSHMEM_VENDOR "0x1af4"
#define IVSHMEM_DEVICE "0x1110"
#define BAR2_INDEX 2

static const char challenge[] = "CANGYAO-IVSHMEM-CHALLENGE-v1\n";
static const char response[] = "CANGYAO-IVSHMEM-RESPONSE-v1\n";

static int path_with_suffix(char *path, size_t path_size, const char *base,
                            const char *suffix)
{
    size_t base_length = strlen(base);
    size_t suffix_length = strlen(suffix);

    if (suffix_length >= path_size || base_length > path_size - suffix_length - 1) {
        return -1;
    }
    memcpy(path, base, base_length);
    memcpy(path + base_length, suffix, suffix_length + 1);
    return 0;
}

static int read_trimmed(const char *path, char *buf, size_t size)
{
    FILE *file;
    size_t length;

    file = fopen(path, "r");
    if (file == NULL) {
        return -1;
    }
    if (fgets(buf, size, file) == NULL) {
        fclose(file);
        return -1;
    }
    fclose(file);
    length = strcspn(buf, "\r\n");
    buf[length] = '\0';
    return 0;
}

static int find_ivshmem(char *device_path, size_t path_size)
{
    DIR *directory;
    struct dirent *entry;
    char path[PATH_MAX];
    char vendor[32];
    char device[32];

    directory = opendir("/sys/bus/pci/devices");
    if (directory == NULL) {
        return -1;
    }
    while ((entry = readdir(directory)) != NULL) {
        if (entry->d_name[0] == '.') {
            continue;
        }
        snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s/vendor",
                 entry->d_name);
        if (read_trimmed(path, vendor, sizeof(vendor)) != 0) {
            continue;
        }
        snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s/device",
                 entry->d_name);
        if (read_trimmed(path, device, sizeof(device)) != 0 ||
            strcmp(vendor, IVSHMEM_VENDOR) != 0 ||
            strcmp(device, IVSHMEM_DEVICE) != 0) {
            continue;
        }
        if (snprintf(device_path, path_size, "/sys/bus/pci/devices/%s",
                     entry->d_name) >= (int)path_size) {
            closedir(directory);
            return -1;
        }
        printf("CANGYAO_IVSHMEM_DEVICE=%s\n", entry->d_name);
        closedir(directory);
        return 0;
    }
    closedir(directory);
    return -1;
}

static int read_bar_span(const char *device_path, uint64_t *span)
{
    char path[PATH_MAX];
    FILE *file;
    unsigned int index;
    unsigned long long start;
    unsigned long long end;
    unsigned long long flags;
    unsigned int line = 0;

    if (path_with_suffix(path, sizeof(path), device_path, "/resource") != 0) {
        return -1;
    }
    file = fopen(path, "r");
    if (file == NULL) {
        return -1;
    }
    while (fscanf(file, "%llx %llx %llx", &start, &end, &flags) == 3) {
        index = line++;
        if (index == BAR2_INDEX) {
            uint64_t length;

            fclose(file);
            if (end < start) {
                return -1;
            }
            length = end - start;
            if (length == UINT64_MAX || length + 1 < sizeof(challenge) ||
                length + 1 > SIZE_MAX) {
                return -1;
            }
            *span = length + 1;
            return 0;
        }
    }
    fclose(file);
    return -1;
}

static int fail_probe(const char *reason)
{
    printf("CANGYAO_IVSHMEM_FAILURE=%s\n", reason);
    fflush(stdout);
    return 1;
}

int main(void)
{
    char device_path[PATH_MAX];
    char resource_path[PATH_MAX];
    uint64_t bar_span;
    size_t challenge_length = sizeof(challenge) - 1;
    size_t response_length = sizeof(response) - 1;
    int resource_fd;
    void *mapping;

    if (find_ivshmem(device_path, sizeof(device_path)) != 0) {
        printf("CANGYAO_IVSHMEM_DEVICE=missing\n");
        return fail_probe("device-missing");
    }
    if (read_bar_span(device_path, &bar_span) != 0) {
        return fail_probe("bar2-invalid");
    }
    if (path_with_suffix(resource_path, sizeof(resource_path), device_path,
                         "/resource2") != 0) {
        return fail_probe("bar2-path");
    }
    printf("CANGYAO_IVSHMEM_BAR2_RESOURCE=%s\n", resource_path);
    printf("CANGYAO_IVSHMEM_BAR2_SIZE=%" PRIu64 "\n", bar_span);

    resource_fd = open(resource_path, O_RDWR | O_SYNC);
    if (resource_fd < 0) {
        return fail_probe("bar2-open");
    }
    mapping = mmap(NULL, (size_t)bar_span, PROT_READ | PROT_WRITE,
                   MAP_SHARED, resource_fd, 0);
    if (mapping == MAP_FAILED) {
        int saved_errno = errno;

        close(resource_fd);
        fprintf(stderr, "ivshmem: mmap BAR2 failed: %s\n",
                strerror(saved_errno));
        return fail_probe("bar2-mmap");
    }
    if (memcmp(mapping, challenge, challenge_length) != 0) {
        munmap(mapping, (size_t)bar_span);
        close(resource_fd);
        return fail_probe("challenge-mismatch");
    }
    printf("CANGYAO_IVSHMEM_CHALLENGE=matched\n");
    memcpy(mapping, response, response_length);
    if (msync(mapping, response_length, MS_SYNC) != 0) {
        int saved_errno = errno;

        munmap(mapping, (size_t)bar_span);
        close(resource_fd);
        fprintf(stderr, "ivshmem: msync BAR2 failed: %s\n",
                strerror(saved_errno));
        return fail_probe("bar2-msync");
    }
    printf("CANGYAO_IVSHMEM_RESPONSE_WRITTEN=1\n");
    fflush(stdout);
    munmap(mapping, (size_t)bar_span);
    close(resource_fd);
    return 0;
}
