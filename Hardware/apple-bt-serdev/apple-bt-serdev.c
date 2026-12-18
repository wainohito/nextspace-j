// SPDX-License-Identifier: GPL-2.0
/*
 * apple-bt-serdev: make the UART Bluetooth of Intel Macs (MacBook8,1 and
 * others with an ACPI BCM2E7C device) show up.
 *
 * Apple's ACPI tables put two devices under the Bluetooth UART: a dummy
 * "apple-uart-ssdc" and the Broadcom chip (BCM2E7C).  Both carry a "baud"
 * property, which is how the serdev core recognises the UART slaves of
 * Apple machines, and a controller takes one slave only: the SSDC device,
 * found first, takes the controller and the chip is dropped
 * ("serial serial0-0: controller busy").  No driver binds to the SSDC
 * device, so Bluetooth is missing.
 *
 * This module removes the SSDC device from the controller (only when no
 * driver is bound to it) and adds the BCM2E7C device in its place, so
 * that hci_uart (hci_bcm, with Apple's ACPI power methods) binds to it.
 * Unloading the module removes the Bluetooth device again.
 *
 * Two more things keep the MacBook8,1 chip from answering:
 *  - hci_bcm calls BTLP(1) ("low power": BT_WAKE driven low) when it
 *    powers the chip down, and BTLP(0) only after powering it up again
 *    (BTPU).  A chip powered up with BT_WAKE low never answers.  BTLP is
 *    replaced with a method that does nothing, after BTLP(0) has set the
 *    pin to an input (the chip stays awake; the SMC handles host wakeup).
 *  - The UART is shared with a debug port of the SSD, selected with PCH
 *    GPIO 36 (high: Bluetooth).  It is set to Bluetooth.
 */
#include <linux/module.h>
#include <linux/acpi.h>
#include <linux/device.h>
#include <linux/dmi.h>
#include <linux/io.h>
#include <linux/serdev.h>
#include <linux/workqueue.h>

static const char *const bt_hids[] = { "BCM2E7C" };

static struct serdev_device *bt_serdev;
static struct delayed_work probe_work;
static int tries;

/* BTLP(Arg0) { } : the AML of an SSDT with this one method */
static int replace_btlp(struct acpi_device *bt)
{
	static const char path[] = "\\_SB_PCI0URT0BLTHBTLP";
	struct {
		struct acpi_table_header h;
		u8 aml[26];
	} __packed t = { };
	acpi_handle btlp;
	acpi_status st;
	char full[64];
	struct acpi_buffer buf = { sizeof(full), full };
	u8 *a = t.aml, sum = 0;
	unsigned int i;

	if (ACPI_FAILURE(acpi_get_handle(bt->handle, "BTLP", &btlp)) ||
	    ACPI_FAILURE(acpi_get_name(btlp, ACPI_FULL_PATHNAME, &buf)) ||
	    strcmp(full, "\\_SB_.PCI0.URT0.BLTH.BTLP"))
		return -ENODEV;
	/* BT_WAKE an input: awake */
	acpi_execute_simple_method(btlp, NULL, 0);

	*a++ = 0x14;			/* MethodOp */
	*a++ = sizeof(t.aml) - 1;	/* PkgLength */
	*a++ = '\\';
	*a++ = 0x2f;			/* MultiNamePrefix */
	*a++ = 5;
	memcpy(a, path + 1, 20);
	a += 20;
	*a++ = 0x01;			/* 1 argument, not serialized */

	memcpy(t.h.signature, ACPI_SIG_SSDT, 4);
	t.h.length = sizeof(t);
	t.h.revision = 2;
	memcpy(t.h.oem_id, "NSJ   ", 6);
	memcpy(t.h.oem_table_id, "BTLPNOP ", 8);
	t.h.oem_revision = 1;
	for (i = 0; i < sizeof(t); i++)
		sum += ((u8 *)&t)[i];
	t.h.checksum = -sum;

	st = acpi_install_method((u8 *)&t);
	if (ACPI_FAILURE(st)) {
		pr_warn("apple-bt-serdev: replacing BTLP failed: %s\n",
			acpi_format_exception(st));
		return -EIO;
	}
	pr_info("apple-bt-serdev: BTLP replaced (BT_WAKE stays an input)\n");
	return 0;
}

/* MacBook8,1: PCH GPIO 36 selects Bluetooth (high) or the SSD debug port */
static void select_bt_uart(void)
{
	unsigned long long gpbs;
	unsigned long reg;
	u32 v, n;

	if (!dmi_match(DMI_PRODUCT_NAME, "MacBook8,1"))
		return;
	if (ACPI_FAILURE(acpi_evaluate_integer(NULL, "\\GPBS", NULL, &gpbs)) ||
	    !gpbs || gpbs > 0xfc00)
		return;
	reg = gpbs + 0x100 + 8 * 36;	/* Lynx Point-LP pin control */
	if (!request_region(reg, 4, "apple-bt-serdev"))
		return;
	v = inl(reg);
	n = (v | BIT(0) | BIT(31)) & ~BIT(2);	/* GPIO, output, high */
	if (n != v) {
		outl(n, reg);
		pr_info("apple-bt-serdev: GPIO 36 %08x -> %08x (UART to Bluetooth)\n", v, n);
	}
	release_region(reg, 4);
}

/* the serdev controller ("serialN") somewhere below dev */
static int find_ctrl(struct device *dev, void *data)
{
	struct device **found = data;
	const char *name = dev_name(dev);

	if (dev->bus && !strcmp(dev->bus->name, "serial") &&
	    !strncmp(name, "serial", 6) && !strchr(name, '-')) {
		*found = dev;
		return 1;
	}
	return device_for_each_child(dev, data, find_ctrl);
}

static bool is_ssdc(struct serdev_device *sd)
{
	struct acpi_device *adev = ACPI_COMPANION(&sd->dev);
	struct acpi_hardware_id *id;

	if (!adev)
		return false;
	/* _CID "apple-uart-ssdc" (ACPICA gives it upper case) */
	list_for_each_entry(id, &adev->pnp.ids, list)
		if (!strcasecmp(id->id, "apple-uart-ssdc"))
			return true;
	return false;
}

/* 0: done or nothing to do; -EAGAIN: try again later */
static int swap_slave(void)
{
	struct acpi_device *bt = NULL, *uart;
	struct device *phys, *cdev = NULL;
	struct serdev_controller *ctrl;
	struct serdev_device *sd;
	int i, ret;

	for (i = 0; i < ARRAY_SIZE(bt_hids) && !bt; i++)
		bt = acpi_dev_get_first_match_dev(bt_hids[i], NULL, -1);
	if (!bt)
		return 0;

	ret = -EAGAIN;
	if (acpi_get_first_physical_node(bt)) {
		/* already enumerated (a fixed kernel): nothing to do */
		ret = 0;
		goto out;
	}
	uart = acpi_dev_parent(bt);
	phys = uart ? acpi_get_first_physical_node(uart) : NULL;
	if (!phys)
		goto out;
	device_for_each_child(phys, &cdev, find_ctrl);
	if (!cdev)
		goto out;
	ctrl = to_serdev_controller(cdev);
	if (ctrl->serdev) {
		if (!is_ssdc(ctrl->serdev)) {
			/* something else: leave the controller alone */
			dev_info(cdev, "apple-bt-serdev: %s is not apple-uart-ssdc, not touching it\n",
				 dev_name(&ctrl->serdev->dev));
			ret = 0;
			goto out;
		}
		if (ctrl->serdev->dev.driver) {
			dev_warn(cdev, "apple-bt-serdev: SSDC device has a driver, not touching it\n");
			ret = 0;
			goto out;
		}
		dev_info(cdev, "apple-bt-serdev: removing %s (apple-uart-ssdc)\n",
			 dev_name(&ctrl->serdev->dev));
		serdev_device_remove(ctrl->serdev);
	}

	select_bt_uart();
	replace_btlp(bt);

	sd = serdev_device_alloc(ctrl);
	if (!sd) {
		ret = -ENOMEM;
		goto out;
	}
	ACPI_COMPANION_SET(&sd->dev, bt);
	ret = serdev_device_add(sd);
	if (ret) {
		dev_err(cdev, "apple-bt-serdev: adding %s failed: %d\n",
			acpi_dev_name(bt), ret);
		serdev_device_put(sd);
		ret = 0;
		goto out;
	}
	acpi_device_set_enumerated(bt);
	bt_serdev = sd;
	dev_info(&sd->dev, "apple-bt-serdev: Bluetooth %s added\n", acpi_dev_name(bt));
	ret = 0;
out:
	acpi_dev_put(bt);
	return ret;
}

static void probe_fn(struct work_struct *w)
{
	/* the UART can come up after this module: try for a minute */
	if (swap_slave() != -EAGAIN)
		return;
	if (++tries < 60)
		schedule_delayed_work(&probe_work, HZ);
	else
		pr_info("apple-bt-serdev: no serdev controller for the Bluetooth UART\n");
}

static int __init apple_bt_serdev_init(void)
{
	if (!dmi_match(DMI_SYS_VENDOR, "Apple Inc."))
		return -ENODEV;
	INIT_DELAYED_WORK(&probe_work, probe_fn);
	schedule_delayed_work(&probe_work, 0);
	return 0;
}

static void __exit apple_bt_serdev_exit(void)
{
	cancel_delayed_work_sync(&probe_work);
	if (bt_serdev) {
		struct acpi_device *adev = ACPI_COMPANION(&bt_serdev->dev);

		serdev_device_remove(bt_serdev);
		if (adev)
			acpi_device_clear_enumerated(adev);
		bt_serdev = NULL;
	}
}

module_init(apple_bt_serdev_init);
module_exit(apple_bt_serdev_exit);

MODULE_ALIAS("acpi*:BCM2E7C:*");
MODULE_DESCRIPTION("Enumerate the UART Bluetooth of Intel Macs hidden by apple-uart-ssdc");
MODULE_AUTHOR("NEXTSPACE-J");
MODULE_VERSION("1.0");
MODULE_LICENSE("GPL");
