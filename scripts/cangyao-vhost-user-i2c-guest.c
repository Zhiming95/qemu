// SPDX-License-Identifier: GPL-2.0-only
// Deterministic guest-side I2C character-device probe.

#include <errno.h>
#include <fcntl.h>
#include <linux/i2c-dev.h>
#include <linux/i2c.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int virtio_adapter(unsigned int index, char *name, size_t name_size)
{
    char sysfs_path[64];
    int fd;
    ssize_t length;

    snprintf(sysfs_path, sizeof(sysfs_path),
             "/sys/class/i2c-dev/i2c-%u/name", index);
    fd = open(sysfs_path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return 0;
    length = read(fd, name, name_size - 1);
    close(fd);
    if (length <= 0)
        return 0;
    name[length] = '\0';
    return strstr(name, "i2c_virtio") != NULL;
}

static int fail_errno(const char *what)
{
    fprintf(stderr, "CANGYAO_VHOST_USER_I2C_ERROR=%s:%s\n", what,
            strerror(errno));
    return 1;
}

static ssize_t read_console_line(int console_fd, char *line, size_t line_size)
{
    size_t length = 0;

    while (length < line_size - 1) {
        char byte;
        ssize_t count = read(console_fd, &byte, sizeof(byte));

        if (count < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (count == 0) {
            errno = EPIPE;
            return -1;
        }
        line[length++] = byte;
        if (byte == '\n') {
            break;
        }
    }
    line[length] = '\0';
    if (!length || line[length - 1] != '\n') {
        errno = EMSGSIZE;
        return -1;
    }
    return 0;
}

static int wait_for_host_token(int console_fd, const char *expected,
                               const char *rejected_marker)
{
    char received[128];

    for (;;) {
        if (read_console_line(console_fd, received, sizeof(received)) < 0) {
            return fail_errno("read_host_token");
        }
        if (strcmp(received, expected) == 0) {
            return 0;
        }
        fprintf(stderr, "%s=1\n", rejected_marker);
        fflush(stderr);
    }
}

int main(void)
{
    unsigned int index;
    int fd = -1;
    char path[32];
    char adapter_name[128];
    int console_fd;
    unsigned char write_buf[] = {1, 2, 3};
    unsigned char read_buf[4] = {0};
    struct i2c_msg messages[2] = {
        {.addr = 0x50, .flags = 0, .len = sizeof(write_buf), .buf = write_buf},
        {.addr = 0x50, .flags = I2C_M_RD, .len = sizeof(read_buf), .buf = read_buf},
    };
    struct i2c_rdwr_ioctl_data transfer = {
        .msgs = messages,
        .nmsgs = 2,
    };

    for (index = 0; index < 32; ++index) {
        snprintf(path, sizeof(path), "/dev/i2c-%u", index);
        memset(adapter_name, 0, sizeof(adapter_name));
        if (!virtio_adapter(index, adapter_name, sizeof(adapter_name))) {
            continue;
        }
        fd = open(path, O_RDWR | O_CLOEXEC);
        if (fd < 0) {
            continue;
        }
        memset(read_buf, 0, sizeof(read_buf));
        if (ioctl(fd, I2C_RDWR, &transfer) == 2 &&
            read_buf[0] == 1 && read_buf[1] == 2 &&
            read_buf[2] == 3 && read_buf[3] == 4) {
            break;
        }
        close(fd);
        fd = -1;
    }
    if (fd < 0) {
        return fail_errno("i2c_rdwr");
    }

    printf("CANGYAO_VHOST_USER_I2C_LINUX=1\n");
    printf("CANGYAO_VHOST_USER_I2C_DEV=%s\n", path);
    printf("CANGYAO_VHOST_USER_I2C_NAME=%s", adapter_name);
    printf("CANGYAO_VHOST_USER_I2C_ADDR=0x50\n");
    printf("CANGYAO_VHOST_USER_I2C_WRITE=010203\n");
    printf("CANGYAO_VHOST_USER_I2C_READ=01020304\n");
    printf("CANGYAO_VHOST_USER_I2C_READY=1\n");
    if (fflush(stdout) != 0) {
        return fail_errno("flush_i2c_proof");
    }
    close(fd);
    console_fd = open("/dev/console", O_RDONLY | O_CLOEXEC);
    if (console_fd < 0) {
        return fail_errno("open_console_for_ack");
    }
    if (wait_for_host_token(console_fd, "CANGYAO_VHOST_USER_I2C_ACK=1\n",
                            "CANGYAO_VHOST_USER_I2C_ACK_REJECTED") != 0) {
        close(console_fd);
        return 1;
    }
    printf("CANGYAO_VHOST_USER_I2C_ACKED=1\n");
    if (fflush(stdout) != 0) {
        close(console_fd);
        return fail_errno("flush_acknowledgement");
    }
    if (wait_for_host_token(console_fd,
                            "CANGYAO_VHOST_USER_I2C_RELEASE=1\n",
                            "CANGYAO_VHOST_USER_I2C_RELEASE_REJECTED") != 0) {
        close(console_fd);
        return 1;
    }
    close(console_fd);
    return 0;
}
