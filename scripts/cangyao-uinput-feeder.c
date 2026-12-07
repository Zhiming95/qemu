/* SPDX-License-Identifier: GPL-2.0-or-later */
/*
 * Private host-input source for the Cangyao vhost-user-input checker.
 *
 * This creates one synthetic evdev device through /dev/uinput, emits a
 * distinctive KEY_F24 press/release pair, and reports the resulting event
 * node.  It is deliberately a small test fixture: it never opens an
 * arbitrary host input device.
 */
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <linux/input-event-codes.h>
#include <linux/uinput.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/time.h>
#include <unistd.h>

static volatile sig_atomic_t stop;

static void on_signal(int signal_number)
{
    (void)signal_number;
    stop = 1;
}

static int emit_event(int fd, __u16 type, __u16 code, __s32 value)
{
    struct input_event event;

    memset(&event, 0, sizeof(event));
    if (gettimeofday(&event.time, NULL) < 0) {
        return -1;
    }
    event.type = type;
    event.code = code;
    event.value = value;
    return write(fd, &event, sizeof(event)) == (ssize_t)sizeof(event) ? 0 : -1;
}

int main(int argc, char **argv)
{
    const char *path_file;
    struct uinput_setup setup;
    char sysname[64] = {0};
    char pattern[128];
    char event_path[256];
    glob_t matches;
    int fd;
    int rc;

    event_path[0] = '\0';

    if (argc != 2) {
        fprintf(stderr, "usage: %s EVENT_PATH_FILE\n", argv[0]);
        return 2;
    }
    path_file = argv[1];

    fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        fprintf(stderr, "open /dev/uinput: %s\n", strerror(errno));
        return 1;
    }
    if (ioctl(fd, UI_SET_EVBIT, EV_KEY) < 0 ||
        ioctl(fd, UI_SET_KEYBIT, KEY_F24) < 0) {
        fprintf(stderr, "configure uinput: %s\n", strerror(errno));
        close(fd);
        return 1;
    }

    memset(&setup, 0, sizeof(setup));
    setup.id.bustype = BUS_USB;
    setup.id.vendor = 0xca09;
    setup.id.product = 0x2401;
    setup.id.version = 1;
    snprintf(setup.name, sizeof(setup.name), "Cangyao vhost input");
    if (ioctl(fd, UI_DEV_SETUP, &setup) < 0 || ioctl(fd, UI_DEV_CREATE) < 0) {
        fprintf(stderr, "create uinput device: %s\n", strerror(errno));
        close(fd);
        return 1;
    }

    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);
    if (ioctl(fd, UI_GET_SYSNAME(sizeof(sysname)), sysname) < 0) {
        fprintf(stderr, "get uinput sysname: %s\n", strerror(errno));
        ioctl(fd, UI_DEV_DESTROY);
        close(fd);
        return 1;
    }
    snprintf(pattern, sizeof(pattern), "/sys/class/input/%s/event*", sysname);
    memset(&matches, 0, sizeof(matches));
    for (int attempt = 0; attempt < 100; attempt++) {
        rc = glob(pattern, 0, NULL, &matches);
        if (rc == 0 && matches.gl_pathc > 0) {
            const char *name = strrchr(matches.gl_pathv[0], '/');
            name = name == NULL ? matches.gl_pathv[0] : name + 1;
            snprintf(event_path, sizeof(event_path), "/dev/input/%s", name);
            break;
        }
        globfree(&matches);
        usleep(10000);
    }
    globfree(&matches);
    if (event_path[0] == '\0') {
        fprintf(stderr, "uinput event node did not appear for %s\n", sysname);
        ioctl(fd, UI_DEV_DESTROY);
        close(fd);
        return 1;
    }

    {
        FILE *output = fopen(path_file, "w");
        if (output == NULL) {
            fprintf(stderr, "open event path file: %s\n", strerror(errno));
            ioctl(fd, UI_DEV_DESTROY);
            close(fd);
            return 1;
        }
        fprintf(output, "%s\n", event_path);
        fclose(output);
    }

    sleep(1);
    while (!stop) {
        if (emit_event(fd, EV_KEY, KEY_F24, 1) < 0 ||
            emit_event(fd, EV_SYN, SYN_REPORT, 0) < 0 ||
            emit_event(fd, EV_KEY, KEY_F24, 0) < 0 ||
            emit_event(fd, EV_SYN, SYN_REPORT, 0) < 0) {
            fprintf(stderr, "write input event: %s\n", strerror(errno));
            break;
        }
        usleep(250000);
    }

    ioctl(fd, UI_DEV_DESTROY);
    close(fd);
    return 0;
}
