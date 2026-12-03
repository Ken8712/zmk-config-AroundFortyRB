#include <errno.h>
#include <string.h>

#include <zephyr/device.h>
#include <zephyr/devicetree.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/init.h>
#include <zephyr/kernel.h>
#include <zephyr/retention/bootmode.h>
#include <zephyr/sys/reboot.h>
#include <zephyr/sys/ring_buffer.h>
#include <zephyr/usb/usb_device.h>

#include "af40_cmd_parse.h"
#include "af40_keep_ble.h"

BUILD_ASSERT(IS_ENABLED(CONFIG_RETENTION_BOOT_MODE),
             "AF40_CMD requires retention boot mode");

static const struct device *const cmd_uart = DEVICE_DT_GET(DT_CHOSEN(af40_cmd_uart));
static struct af40_cmd_parser parser;
RING_BUF_DECLARE(tx_buffer, 256);

static void reboot_work_handler(struct k_work *work)
{
    ARG_UNUSED(work);
    sys_reboot(SYS_REBOOT_WARM);
}

K_WORK_DELAYABLE_DEFINE(reboot_work, reboot_work_handler);

static void reply(const struct device *dev, const char *text, size_t len)
{
    if (ring_buf_space_get(&tx_buffer) >= len) {
        ring_buf_put(&tx_buffer, (const uint8_t *)text, len);
        uart_irq_tx_enable(dev);
    }
}

static void uart_callback(const struct device *dev, void *user_data)
{
    uint8_t c;

    ARG_UNUSED(user_data);
    while (uart_irq_update(dev) && uart_irq_is_pending(dev)) {
        if (uart_irq_rx_ready(dev)) {
            while (uart_fifo_read(dev, &c, 1) == 1) {
                switch (af40_cmd_feed(&parser, c)) {
                case AF40_CMD_WHO: {
                    static const char response[] = "AF40 " CONFIG_AF40_CMD_SIDE " 1\r\n";
                    reply(dev, response, sizeof(response) - 1);
                    break;
                }
                case AF40_CMD_BOOT: {
                    if (bootmode_set(BOOT_MODE_TYPE_BOOTLOADER) < 0) {
                        static const char error_response[] = "AF40 NG\r\n";
                        reply(dev, error_response, sizeof(error_response) - 1);
                        break;
                    }
                    static const char response[] = "AF40 OK\r\n";
                    reply(dev, response, sizeof(response) - 1);
                    k_work_schedule(&reboot_work, K_MSEC(100));
                    break;
                }
                case AF40_CMD_NONE:
                    break;
                }
            }
        }
        if (uart_irq_tx_ready(dev)) {
            uint8_t *data;
            uint32_t len = ring_buf_get_claim(&tx_buffer, &data, 64);
            if (len == 0) {
                uart_irq_tx_disable(dev);
            } else {
                int sent = uart_fifo_fill(dev, data, len);
                ring_buf_get_finish(&tx_buffer, sent > 0 ? sent : 0);
                if (sent <= 0) {
                    break;
                }
            }
        }
    }
}

static int af40_cmd_init(void)
{
    if (!device_is_ready(cmd_uart)) {
        return -ENODEV;
    }
    af40_cmd_parser_init(&parser);
    int err = uart_irq_callback_user_data_set(cmd_uart, uart_callback, NULL);
    if (err) {
        return err;
    }
    uart_irq_rx_enable(cmd_uart);
#if !IS_ENABLED(CONFIG_ZMK_USB)
    /* 左では ZMK の usb.c が先に有効化するため -EALREADY になる。 */
    err = usb_enable(NULL);
    if (err && err != -EALREADY) {
        return err;
    }
#endif
    return 0;
}

SYS_INIT(af40_cmd_init, APPLICATION, 99);

#if IS_ENABLED(CONFIG_AF40_KEEP_BLE)
#include <zephyr/settings/settings.h>
#include <zmk/endpoints.h>
#include <zmk/events/usb_conn_state_changed.h>
#include <zmk/usb.h>

BUILD_ASSERT(ZMK_USB_CONN_NONE == 0, "Unexpected ZMK_USB_CONN_NONE value");
BUILD_ASSERT(ZMK_USB_CONN_POWERED == 1, "Unexpected ZMK_USB_CONN_POWERED value");
BUILD_ASSERT(ZMK_USB_CONN_HID == 2, "Unexpected ZMK_USB_CONN_HID value");

static int af40_settings_commit(void)
{
    return zmk_endpoint_set_preferred_transport(ZMK_TRANSPORT_BLE);
}

SETTINGS_STATIC_HANDLER_DEFINE_WITH_CPRIO(af40, "af40", NULL, NULL,
                                          af40_settings_commit, NULL, 1);

static int af40_usb_listener(const zmk_event_t *event)
{
    static enum af40_usb_conn_state previous = AF40_USB_CONN_NONE;
    const struct zmk_usb_conn_state_changed *changed = as_zmk_usb_conn_state_changed(event);
    enum af40_usb_conn_state current = af40_keep_ble_from_zmk(changed->conn_state);

    if (af40_keep_ble_should_restore(previous, current)) {
        zmk_endpoint_set_preferred_transport(ZMK_TRANSPORT_BLE);
    }
    previous = current;
    return ZMK_EV_EVENT_BUBBLE;
}

ZMK_LISTENER(af40_usb_listener, af40_usb_listener);
ZMK_SUBSCRIPTION(af40_usb_listener, zmk_usb_conn_state_changed);
#endif
