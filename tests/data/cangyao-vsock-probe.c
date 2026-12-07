/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/vm_sockets.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

static int write_all(int fd, const char *buf, size_t len)
{
    while (len != 0) {
        ssize_t n = write(fd, buf, len);

        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n <= 0) {
            return -1;
        }
        buf += n;
        len -= (size_t)n;
    }
    return 0;
}

static int read_exact(int fd, char *buf, size_t len)
{
    size_t done = 0;

    while (done != len) {
        ssize_t n = read(fd, buf + done, len - done);

        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n <= 0) {
            return -1;
        }
        done += (size_t)n;
    }
    return 0;
}

static int read_local_cid(unsigned int *cid)
{
    int fd = open("/dev/vsock", O_RDONLY | O_CLOEXEC);

    if (fd < 0) {
        return -1;
    }
    if (ioctl(fd, IOCTL_VM_SOCKETS_GET_LOCAL_CID, cid) < 0) {
        int saved_errno = errno;

        close(fd);
        errno = saved_errno;
        return -1;
    }
    close(fd);
    return 0;
}

static int find_vsock_driver(char *driver_name, size_t driver_size,
                             char *device_name, size_t device_size)
{
    DIR *drivers;
    struct dirent *driver_entry;

    drivers = opendir("/sys/bus/virtio/drivers");
    if (drivers == NULL) {
        return -1;
    }
    while ((driver_entry = readdir(drivers)) != NULL) {
        DIR *devices;
        struct dirent *device_entry;
        char path[PATH_MAX];

        if (driver_entry->d_name[0] == '.' ||
            strstr(driver_entry->d_name, "vsock") == NULL) {
            continue;
        }
        if (snprintf(path, sizeof(path), "/sys/bus/virtio/drivers/%s",
                     driver_entry->d_name) >= (int)sizeof(path)) {
            continue;
        }
        devices = opendir(path);
        if (devices == NULL) {
            continue;
        }
        while ((device_entry = readdir(devices)) != NULL) {
            char device_path[PATH_MAX];

            if (device_entry->d_name[0] == '.' ||
                strncmp(device_entry->d_name, "virtio", 6) != 0 ||
                strcmp(device_entry->d_name, "bind") == 0 ||
                strcmp(device_entry->d_name, "unbind") == 0 ||
                strcmp(device_entry->d_name, "uevent") == 0 ||
                strcmp(device_entry->d_name, "module") == 0) {
                continue;
            }
            if (snprintf(device_path, sizeof(device_path), "%s/%s", path,
                         device_entry->d_name) >= (int)sizeof(device_path) ||
                access(device_path, F_OK) != 0) {
                continue;
            }
            if (snprintf(driver_name, driver_size, "%s", driver_entry->d_name) >=
                    (int)driver_size ||
                snprintf(device_name, device_size, "%s", device_entry->d_name) >=
                    (int)device_size) {
                closedir(devices);
                closedir(drivers);
                return -1;
            }
            closedir(devices);
            closedir(drivers);
            return 0;
        }
        closedir(devices);
    }
    closedir(drivers);
    return -1;
}

int main(int argc, char **argv)
{
    const char *payload = argc > 1 ? argv[1] : "cangyao-vsock-payload";
    const char *reply = "cangyao-vsock-reply";
    struct sockaddr_vm address = {
        .svm_family = AF_VSOCK,
        .svm_cid = VMADDR_CID_HOST,
        .svm_port = 4242,
    };
    char driver_name[128];
    char device_name[128];
    char received[64] = {0};
    unsigned int local_cid;
    int fd;

    alarm(15);
    if (read_local_cid(&local_cid) != 0) {
        printf("CANGYAO_VSOCK_LOCAL_CID_ERR=%s\n", strerror(errno));
        return 2;
    }
    printf("CANGYAO_VSOCK_LOCAL_CID=%u\n", local_cid);
    if (find_vsock_driver(driver_name, sizeof(driver_name), device_name,
                          sizeof(device_name)) != 0) {
        printf("CANGYAO_VSOCK_DRIVER_BOUND=0\n");
        return 3;
    }
    printf("CANGYAO_VSOCK_DRIVER=%s/%s\n", driver_name, device_name);
    printf("CANGYAO_VSOCK_DRIVER_BOUND=1\n");

    fd = socket(AF_VSOCK, SOCK_STREAM, 0);
    if (fd < 0) {
        printf("CANGYAO_VSOCK_SOCKET_ERR=%s\n", strerror(errno));
        return 4;
    }
    printf("CANGYAO_VSOCK_SOCKET=created\n");
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) < 0) {
        printf("CANGYAO_VSOCK_CONNECT_ERR=%s\n", strerror(errno));
        close(fd);
        return 5;
    }
    if (write_all(fd, payload, strlen(payload)) < 0 ||
        read_exact(fd, received, strlen(reply)) < 0) {
        printf("CANGYAO_VSOCK_IO_ERR=%s\n", strerror(errno));
        close(fd);
        return 6;
    }
    received[strlen(reply)] = '\0';
    if (strcmp(received, reply) != 0) {
        printf("CANGYAO_VSOCK_REPLY_BAD=%s\n", received);
        close(fd);
        return 7;
    }
    printf("CANGYAO_VSOCK_PAYLOAD=%s\n", payload);
    printf("CANGYAO_VSOCK_REPLY=%s\n", received);
    close(fd);
    return 0;
}
