#include <assert.h>

#include "../../src/af40_keep_ble.h"

int main(void)
{
    assert(af40_keep_ble_should_restore(AF40_USB_CONN_NONE, AF40_USB_CONN_POWERED));
    assert(af40_keep_ble_should_restore(AF40_USB_CONN_NONE, AF40_USB_CONN_HID));
    assert(!af40_keep_ble_should_restore(AF40_USB_CONN_HID, AF40_USB_CONN_POWERED));
    assert(!af40_keep_ble_should_restore(AF40_USB_CONN_HID, AF40_USB_CONN_HID));
    assert(!af40_keep_ble_should_restore(AF40_USB_CONN_POWERED, AF40_USB_CONN_HID));
    return 0;
}
