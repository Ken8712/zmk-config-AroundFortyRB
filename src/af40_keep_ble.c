#include "af40_keep_ble.h"

bool af40_keep_ble_should_restore(enum af40_usb_conn_state from,
                                  enum af40_usb_conn_state to)
{
    return from == AF40_USB_CONN_NONE &&
           (to == AF40_USB_CONN_POWERED || to == AF40_USB_CONN_HID);
}
