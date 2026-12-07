// SPDX-License-Identifier: GPL-2.0-only
// Minimal guest-side GPIO character-device probe for the Cangyao vhost-user
// GPIO evidence path.  It exercises the Linux GPIO ABI, not a host GPIO.

#include <errno.h>
#include <fcntl.h>
#include <linux/gpio.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int fail_errno(const char *what)
{
    fprintf(stderr, "CANGYAO_VHOST_USER_GPIO_ERROR=%s:%s\n", what,
            strerror(errno));
    return 1;
}

int main(void)
{
    char path[32];
    struct gpiochip_info chip;
    struct gpioline_info line;
    struct gpiohandle_request request;
    struct gpiohandle_data data;
    int chip_fd = -1;
    int handle_fd = -1;
    unsigned int index;

    for (index = 0; index < 32; ++index) {
        snprintf(path, sizeof(path), "/dev/gpiochip%u", index);
        chip_fd = open(path, O_RDWR | O_CLOEXEC);
        if (chip_fd < 0)
            continue;

        memset(&chip, 0, sizeof(chip));
        if (ioctl(chip_fd, GPIO_GET_CHIPINFO_IOCTL, &chip) < 0) {
            close(chip_fd);
            chip_fd = -1;
            continue;
        }
        fprintf(stderr, "CANGYAO_VHOST_USER_GPIO_SEEN=%s:%s:%s:%u\n",
                path, chip.name, chip.label, chip.lines);
        if (chip.lines < 1) {
            close(chip_fd);
            chip_fd = -1;
            continue;
        }
        if (strcmp(chip.label, "virtio0") != 0) {
            close(chip_fd);
            chip_fd = -1;
            continue;
        }
        fprintf(stderr, "CANGYAO_VHOST_USER_GPIO_CHIPINFO=%s:%s:%u\n",
                chip.name, chip.label, chip.lines);

        memset(&line, 0, sizeof(line));
        line.line_offset = 0;
        if (ioctl(chip_fd, GPIO_GET_LINEINFO_IOCTL, &line) < 0) {
            fprintf(stderr,
                    "CANGYAO_VHOST_USER_GPIO_LINEINFO_ERROR=%s:%d\n",
                    strerror(errno), errno);
            close(chip_fd);
            chip_fd = -1;
            continue;
        }
        fprintf(stderr, "CANGYAO_VHOST_USER_GPIO_CANDIDATE=%s:%u:%u:%s\n",
                path, chip.lines, line.flags,
                line.name[0] ? line.name : "<unnamed>");

        memset(&request, 0, sizeof(request));
        request.lineoffsets[0] = 0;
        request.flags = GPIOHANDLE_REQUEST_OUTPUT;
        request.default_values[0] = 0;
        request.lines = 1;
        snprintf(request.consumer_label, sizeof(request.consumer_label),
                 "cangyao-vhost-gpio");
        if (ioctl(chip_fd, GPIO_GET_LINEHANDLE_IOCTL, &request) == 0) {
            handle_fd = request.fd;
            break;
        }
        close(chip_fd);
        chip_fd = -1;
    }
    if (chip_fd < 0) {
        fprintf(stderr, "CANGYAO_VHOST_USER_GPIO_ERROR=line_handle:%s:%d\n",
                strerror(errno), errno);
        return fail_errno("line_handle");
    }

    memset(&data, 0, sizeof(data));
    data.values[0] = 1;
    if (ioctl(handle_fd, GPIOHANDLE_SET_LINE_VALUES_IOCTL, &data) < 0)
        return fail_errno("set_value");
    memset(&data, 0, sizeof(data));
    if (ioctl(handle_fd, GPIOHANDLE_GET_LINE_VALUES_IOCTL, &data) < 0)
        return fail_errno("get_value");

    printf("CANGYAO_VHOST_USER_GPIO_LINUX=1\n");
    printf("CANGYAO_VHOST_USER_GPIO_CHIP=%s\n", path);
    printf("CANGYAO_VHOST_USER_GPIO_NAME=%s\n",
           line.name[0] ? line.name : "<unnamed>");
    printf("CANGYAO_VHOST_USER_GPIO_LINES=%u\n", chip.lines);
    printf("CANGYAO_VHOST_USER_GPIO_SET=1\n");
    printf("CANGYAO_VHOST_USER_GPIO_GET=%u\n", data.values[0]);
    printf("CANGYAO_VHOST_USER_GPIO_READY=1\n");

    close(handle_fd);
    close(chip_fd);
    return data.values[0] == 1 ? 0 : 1;
}
