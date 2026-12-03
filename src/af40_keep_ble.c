#include "af40_keep_ble.h"

bool af40_keep_ble_should_restore(enum af40_usb_conn_state from,
                                  enum af40_usb_conn_state to)
{
    return from == AF40_USB_CONN_NONE &&
           (to == AF40_USB_CONN_POWERED || to == AF40_USB_CONN_HID);
}

enum af40_usb_conn_state af40_keep_ble_from_zmk(int state)
{
    switch (state) {
    case 0:
        return AF40_USB_CONN_NONE;
    case 1:
        return AF40_USB_CONN_POWERED;
    case 2:
        return AF40_USB_CONN_HID;
    default:
        /* Unknown states must not be treated as a USB disconnect. */
        return AF40_USB_CONN_POWERED;
    }
}
