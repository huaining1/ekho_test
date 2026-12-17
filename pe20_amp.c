#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#define GPIO_MODE_OUT_PP 3
#define GPIO_CMD_SET_MODE _IO('C', 0)
#define GPIO_CMD_SET_LEVEL _IO('C', 2)

struct gpio_arg {
    unsigned int group;
    unsigned int bits;
    unsigned int mode;
    unsigned int level;
};

int main(int argc, char **argv)
{
    struct gpio_arg arg;
    int fd;
    int level = 1;

    if (argc > 1)
        level = atoi(argv[1]) ? 1 : 0;

    arg.group = 4;
    arg.bits = 20;
    arg.mode = GPIO_MODE_OUT_PP;
    arg.level = level;

    fd = open("/dev/sunxi_gpio", O_RDWR);
    if (fd < 0) {
        fprintf(stderr, "open /dev/sunxi_gpio: %s\n", strerror(errno));
        return 1;
    }
    if (ioctl(fd, GPIO_CMD_SET_MODE, &arg) < 0) {
        fprintf(stderr, "set mode: %s\n", strerror(errno));
        close(fd);
        return 1;
    }
    if (ioctl(fd, GPIO_CMD_SET_LEVEL, &arg) < 0) {
        fprintf(stderr, "set level: %s\n", strerror(errno));
        close(fd);
        return 1;
    }
    close(fd);
    printf("PE20 level %d\n", level);
    return 0;
}
