// SPDX-License-Identifier: GPL-2.0-or-later
// Deterministic guest-side SPI character-device probe.

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/spi/spidev.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int fail_errno(const char *what)
{
    fprintf(stderr, "CANGYAO_VHOST_USER_SPI_ERROR=%s:%s\n", what,
            strerror(errno));
    return 1;
}

int main(void)
{
    DIR *dir;
    struct dirent *entry;
    int fd = -1;
    int controller = -1;
    int chip_select = -1;
    char device_name[NAME_MAX + 1];
    char path[PATH_MAX];
    char driver_path[PATH_MAX];
    char controller_name[32];
    unsigned char tx[] = {0xa5, 0x5a};
    unsigned char rx[] = {0, 0};
    struct spi_ioc_transfer transfer = {
        .tx_buf = (unsigned long)tx,
        .rx_buf = (unsigned long)rx,
        .len = sizeof(tx),
        .speed_hz = 10000,
        .bits_per_word = 8,
    };
    unsigned char mode = SPI_MODE_0;
    unsigned char bits = 8;
    unsigned int speed = 10000;

    dir = opendir("/sys/class/spidev");
    if (!dir)
        return fail_errno("open_spidev_class");

    while ((entry = readdir(dir)) != NULL) {
        int parsed_controller;
        int parsed_cs;

        if (sscanf(entry->d_name, "spidev%d.%d", &parsed_controller,
                   &parsed_cs) != 2)
            continue;
        snprintf(controller_name, sizeof(controller_name), "spi%d",
                 parsed_controller);
        snprintf(driver_path, sizeof(driver_path),
                 "/sys/class/spi_master/%s/device/driver",
                 controller_name);
        if (!realpath(driver_path, path))
            continue;
        if (!strstr(path, "spi_virtio"))
            continue;
        controller = parsed_controller;
        chip_select = parsed_cs;
        strncpy(device_name, entry->d_name, sizeof(device_name) - 1);
        device_name[sizeof(device_name) - 1] = '\0';
        break;
    }
    closedir(dir);

    if (controller < 0)
        return fail_errno("find_virtio_spi_child");

    snprintf(path, sizeof(path), "/dev/%s", device_name);
    fd = open(path, O_RDWR | O_CLOEXEC);
    if (fd < 0)
        return fail_errno("open_spidev");
    if (ioctl(fd, SPI_IOC_WR_MODE, &mode) < 0 ||
        ioctl(fd, SPI_IOC_WR_BITS_PER_WORD, &bits) < 0 ||
        ioctl(fd, SPI_IOC_WR_MAX_SPEED_HZ, &speed) < 0 ||
        ioctl(fd, SPI_IOC_MESSAGE(1), &transfer) != (int)sizeof(tx)) {
        close(fd);
        return fail_errno("spi_transfer");
    }
    close(fd);

    printf("CANGYAO_VHOST_USER_SPI_LINUX=1\n");
    printf("CANGYAO_VHOST_USER_SPI_DEV=%s\n", path);
    printf("CANGYAO_VHOST_USER_SPI_CONTROLLER=spi%d\n", controller);
    printf("CANGYAO_VHOST_USER_SPI_CS=%d\n", chip_select);
    printf("CANGYAO_VHOST_USER_SPI_WRITE=a55a\n");
    printf("CANGYAO_VHOST_USER_SPI_READ=%02x%02x\n", rx[0], rx[1]);
    printf("CANGYAO_VHOST_USER_SPI_READY=1\n");
    return (rx[0] == 1 && rx[1] == 2) ? 0 : 1;
}
