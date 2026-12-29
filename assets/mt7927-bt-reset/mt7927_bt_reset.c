// SPDX-License-Identifier: GPL-2.0-only
/*
 * Loading this module resets the MediaTek MT7927 Bluetooth controller of the
 * ASUS ROG STRIX X870E-E through its hardware reset line: the mainboard's ACPI
 * tables offer it as the Power Resource for Reset (_PRR) of the USB port.
 * Same calls as usb_acpi_port_prr_reset() in newer kernels.
 */
#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/acpi.h>
#include <linux/module.h>
#include <linux/slab.h>

#define BT_PORT "\\_SB.PCI0.GPP7.UP00.DP40.UP00.DP60.XH00.RHUB.POTG"

static int __init mt7927_bt_reset_init(void)
{
	struct acpi_buffer buffer = { ACPI_ALLOCATE_BUFFER, NULL };
	union acpi_object *pkg, *ref;
	acpi_handle port;
	acpi_status status;
	int ret = -ENODEV;

	if (ACPI_FAILURE(acpi_get_handle(NULL, BT_PORT, &port)))
		return ret;

	if (ACPI_FAILURE(acpi_evaluate_object(port, "_PRR", NULL, &buffer)))
		return ret;

	pkg = buffer.pointer;
	if (!pkg || pkg->type != ACPI_TYPE_PACKAGE || pkg->package.count != 1)
		goto out;

	ref = &pkg->package.elements[0];
	if (ref->type != ACPI_TYPE_LOCAL_REFERENCE || !ref->reference.handle)
		goto out;

	status = acpi_evaluate_object(ref->reference.handle, "_RST", NULL, NULL);
	if (ACPI_FAILURE(status)) {
		pr_err("_RST failed: %s\n", acpi_format_exception(status));
		ret = -EIO;
		goto out;
	}

	pr_info("Bluetooth controller reset\n");
	ret = 0;
out:
	kfree(buffer.pointer);
	return ret;
}

static void __exit mt7927_bt_reset_exit(void)
{
}

module_init(mt7927_bt_reset_init);
module_exit(mt7927_bt_reset_exit);

MODULE_DESCRIPTION("Reset the MT7927 Bluetooth controller through ACPI _PRR");
MODULE_LICENSE("GPL");
