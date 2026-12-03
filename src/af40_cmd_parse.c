#include "af40_cmd_parse.h"

#include <string.h>

void af40_cmd_parser_init(struct af40_cmd_parser *p)
{
    p->len = 0;
    p->overflow = false;
}

enum af40_cmd af40_cmd_feed(struct af40_cmd_parser *p, uint8_t c)
{
    enum af40_cmd cmd = AF40_CMD_NONE;

    if (c == '\r') {
        return cmd;
    }
    if (c == '\n') {
        if (!p->overflow && p->len == sizeof("AF40 WHO") - 1 &&
            memcmp(p->buf, "AF40 WHO", sizeof("AF40 WHO") - 1) == 0) {
            cmd = AF40_CMD_WHO;
        } else if (!p->overflow && p->len == sizeof("AF40 BOOT") - 1 &&
                   memcmp(p->buf, "AF40 BOOT", sizeof("AF40 BOOT") - 1) == 0) {
            cmd = AF40_CMD_BOOT;
        }
        af40_cmd_parser_init(p);
    } else if (!p->overflow) {
        if (p->len == sizeof(p->buf) - 1) {
            p->overflow = true;
        } else {
            p->buf[p->len++] = c;
        }
    }
    return cmd;
}
