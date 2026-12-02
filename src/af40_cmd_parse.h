#ifndef AF40_CMD_PARSE_H
#define AF40_CMD_PARSE_H

#include <stdbool.h>
#include <stdint.h>

enum af40_cmd { AF40_CMD_NONE, AF40_CMD_WHO, AF40_CMD_BOOT };
struct af40_cmd_parser { char buf[33]; uint8_t len; bool overflow; };

void af40_cmd_parser_init(struct af40_cmd_parser *p);
enum af40_cmd af40_cmd_feed(struct af40_cmd_parser *p, uint8_t c);

#endif
