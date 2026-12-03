#ifndef AF40_KEEP_BLE_H
#define AF40_KEEP_BLE_H

#include <stdbool.h>

enum af40_usb_conn_state {
    AF40_USB_CONN_NONE,
    AF40_USB_CONN_POWERED,
    AF40_USB_CONN_HID,
};

bool af40_keep_ble_should_restore(enum af40_usb_conn_state from,
                                  enum af40_usb_conn_state to);
enum af40_usb_conn_state af40_keep_ble_from_zmk(int state);

#endif
