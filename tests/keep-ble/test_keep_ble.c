#include <assert.h>

#include "../../src/af40_keep_ble.h"

int main(void)
{
    assert(af40_keep_ble_from_zmk(0) == AF40_USB_CONN_NONE);
    assert(af40_keep_ble_from_zmk(1) == AF40_USB_CONN_POWERED);
    assert(af40_keep_ble_from_zmk(2) == AF40_USB_CONN_HID);
    assert(af40_keep_ble_from_zmk(99) == AF40_USB_CONN_POWERED);

    assert(af40_keep_ble_should_restore(AF40_USB_CONN_NONE, AF40_USB_CONN_POWERED));
    assert(af40_keep_ble_should_restore(AF40_USB_CONN_NONE, AF40_USB_CONN_HID));
    assert(!af40_keep_ble_should_restore(AF40_USB_CONN_NONE, AF40_USB_CONN_NONE));
    assert(!af40_keep_ble_should_restore(AF40_USB_CONN_HID, AF40_USB_CONN_POWERED));
    assert(!af40_keep_ble_should_restore(AF40_USB_CONN_HID, AF40_USB_CONN_HID));
    assert(!af40_keep_ble_should_restore(AF40_USB_CONN_POWERED, AF40_USB_CONN_HID));

    enum af40_usb_conn_state previous = AF40_USB_CONN_NONE;
    enum af40_usb_conn_state current = af40_keep_ble_from_zmk(1);
    assert(af40_keep_ble_should_restore(previous, current));
    previous = current;
    current = af40_keep_ble_from_zmk(0);
    assert(!af40_keep_ble_should_restore(previous, current));
    previous = current;
    current = af40_keep_ble_from_zmk(1);
    assert(af40_keep_ble_should_restore(previous, current));
    return 0;
}
