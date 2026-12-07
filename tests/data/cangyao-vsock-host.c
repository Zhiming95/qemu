/* SPDX-License-Identifier: GPL-2.0-or-later */
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static int read_all(int fd, char *buf, size_t len)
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

int main(int argc, char **argv)
{
    const char *path = argc > 1 ? argv[1] : NULL;
    const char *expected = argc > 2 ? argv[2] : "cangyao-vsock-payload";
    const char *reply = "cangyao-vsock-reply";
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    char received[256] = {0};
    size_t expected_length;
    int server;
    int client;

    expected_length = strlen(expected);
    if (path == NULL || strlen(path) == 0 || strlen(path) >= sizeof(address.sun_path) ||
        expected_length == 0 || expected_length >= sizeof(received)) {
        fprintf(stderr, "usage: %s SOCKET [PAYLOAD]\n", argv[0]);
        return 64;
    }
    memcpy(address.sun_path, path, strlen(path) + 1);
    server = socket(AF_UNIX, SOCK_STREAM, 0);
    if (server < 0 || bind(server, (struct sockaddr *)&address,
                            sizeof(address)) < 0 || listen(server, 1) < 0) {
        perror("cangyao-vsock-host listen");
        return 1;
    }
    printf("CANGYAO_VSOCK_HOST_READY=1\n");
    fflush(stdout);
    client = accept(server, NULL, NULL);
    if (client < 0 || read_all(client, received, expected_length) < 0) {
        perror("cangyao-vsock-host receive");
        return 2;
    }
    received[expected_length] = '\0';
    if (strcmp(received, expected) != 0) {
        fprintf(stderr, "CANGYAO_VSOCK_HOST_PAYLOAD_BAD=%s\n", received);
        return 3;
    }
    if (write_all(client, reply, strlen(reply)) < 0) {
        perror("cangyao-vsock-host send");
        return 4;
    }
    printf("CANGYAO_VSOCK_HOST_PAYLOAD=%s\n", received);
    printf("CANGYAO_VSOCK_HOST_REPLY=%s\n", reply);
    fflush(stdout);
    close(client);
    close(server);
    unlink(path);
    return 0;
}
