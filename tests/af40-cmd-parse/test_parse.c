#include <assert.h>
#include <stddef.h>
#include <string.h>

#include "../../src/af40_cmd_parse.h"

static enum af40_cmd feed(struct af40_cmd_parser *p, const char *s, size_t len)
{
    enum af40_cmd result = AF40_CMD_NONE;

    for (size_t i = 0; i < len; i++) {
        enum af40_cmd cmd = af40_cmd_feed(p, (uint8_t)s[i]);
        if (cmd != AF40_CMD_NONE) {
            assert(result == AF40_CMD_NONE);
            result = cmd;
        }
    }
    return result;
}

#define FEED(p, s) feed((p), (s), sizeof(s) - 1)

int main(void)
{
    struct af40_cmd_parser p;
    af40_cmd_parser_init(&p);

    assert(FEED(&p, "AF40 WHO\n") == AF40_CMD_WHO);
    assert(FEED(&p, "AF40 BOOT\r\n") == AF40_CMD_BOOT);
    assert(FEED(&p, "AF40 BOOTX\n") == AF40_CMD_NONE);
    assert(FEED(&p, "af40 boot\n") == AF40_CMD_NONE);
    assert(FEED(&p, "AF40  BOOT\n") == AF40_CMD_NONE);
    assert(FEED(&p, "123456789012345678901234567890123\n") == AF40_CMD_NONE);
    assert(FEED(&p, "AF40 BOOT\n") == AF40_CMD_BOOT);
    assert(FEED(&p, "12345678901234567890123456789012\n") == AF40_CMD_NONE);
    assert(FEED(&p, "AF40 BOOT\0\n") == AF40_CMD_NONE);
    assert(FEED(&p, "AF40\r WHO\n") == AF40_CMD_WHO);
    assert(FEED(&p, "AF40 B") == AF40_CMD_NONE);
    assert(FEED(&p, "OOT\n") == AF40_CMD_BOOT);
    return 0;
}
