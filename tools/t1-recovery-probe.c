// SPDX-License-Identifier: GPL-2.0-only
// Read-only probe: send "getenv auto-boot" to an Apple T1 in recovery
// mode (05ac:1281) with raw control transfers and print libusb's result codes.
#include <libusb-1.0/libusb.h>
#include <stdio.h>
#include <string.h>

int main(void)
{
	libusb_context *ctx; libusb_device_handle *h; int r;
	unsigned char buf[256];
	const char *cmd = "getenv auto-boot";

	libusb_init(&ctx);
	h = libusb_open_device_with_vid_pid(ctx, 0x05ac, 0x1281);
	if (!h) { puts("open failed"); return 1; }
	libusb_set_auto_detach_kernel_driver(h, 1);
	r = libusb_get_configuration(h, (int *)buf);
	printf("get_configuration: %s (config %d)\n", libusb_error_name(r), *(int *)buf);
	r = libusb_claim_interface(h, 0);
	printf("claim interface 0: %s\n", libusb_error_name(r));

	for (int req = 0; req <= 1; req++) {
		memset(buf, 0, sizeof(buf)); strcpy((char *)buf, cmd);
		r = libusb_control_transfer(h, 0x40, req, 0, 0, buf, strlen(cmd) + 1, 3000);
		printf("send  (0x40, req %d): %s\n", req, r < 0 ? libusb_error_name(r) : "ok");
		memset(buf, 0, sizeof(buf));
		r = libusb_control_transfer(h, 0xC0, 0, 0, 0, buf, 255, 3000);
		if (r < 0) printf("reply (0xC0, req 0): %s\n", libusb_error_name(r));
		else printf("reply (0xC0, req 0): %d bytes: \"%.*s\"\n", r, r, buf);
	}
	/* DFU-class GETSTATUS on interface 0 (class 0xFE/1): is it really DFU? */
	r = libusb_control_transfer(h, 0xA1, 3, 0, 0, buf, 6, 3000);
	if (r < 0) printf("DFU GETSTATUS: %s\n", libusb_error_name(r));
	else printf("DFU GETSTATUS: %d bytes, status=%u state=%u\n", r, buf[0], buf[4]);

	libusb_release_interface(h, 0); libusb_close(h); libusb_exit(ctx);
	return 0;
}
