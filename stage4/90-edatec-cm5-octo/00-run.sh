#!/bin/bash -e

TARGET_KVER="6.18.65+rpt-rpi-2712"

# 1. Install prebuilt LCD firmware, Device Tree overlays, and AXS5106L kernel module
install -d -m 755 "${ROOTFS_DIR}/lib/firmware"
install -m 644 files/panel.bin "${ROOTFS_DIR}/lib/firmware/panel.bin"

install -d -m 755 "${ROOTFS_DIR}/boot/firmware/overlays"
install -m 644 files/axs5106l-i2c3.dtbo "${ROOTFS_DIR}/boot/firmware/overlays/axs5106l-i2c3.dtbo"
install -m 644 files/lcd-pwm-bl-gpio12.dtbo "${ROOTFS_DIR}/boot/firmware/overlays/lcd-pwm-bl-gpio12.dtbo"

MOD_DIR="${ROOTFS_DIR}/lib/modules/${TARGET_KVER}/updates"
if [ ! -d "${ROOTFS_DIR}/lib/modules/${TARGET_KVER}" ]; then
	echo "ERROR: Target kernel modules directory /lib/modules/${TARGET_KVER} not found." >&2
	echo "       Ensure stage0/02-firmware/01-packages pins linux-image-${TARGET_KVER}." >&2
	exit 1
fi
install -d -m 755 "${MOD_DIR}"
install -m 644 files/axs5106l.ko.xz "${MOD_DIR}/axs5106l.ko.xz"

# 2. Enable i2c-dev module autoload and install wl-mirror helper script
install -d -m 755 "${ROOTFS_DIR}/etc/modules-load.d"
printf 'i2c-dev\n' > "${ROOTFS_DIR}/etc/modules-load.d/i2c-dev.conf"
chmod 644 "${ROOTFS_DIR}/etc/modules-load.d/i2c-dev.conf"

install -d -m 755 "${ROOTFS_DIR}/usr/local/bin"
install -m 755 files/spi-mirror-ctl "${ROOTFS_DIR}/usr/local/bin/spi-mirror-ctl"

# 3. Cleanly update /boot/firmware/config.txt (enable I2C1/SPI0 in-place, append overlays under existing [all])
CONFIG_TXT="${ROOTFS_DIR}/boot/firmware/config.txt"
if [ ! -f "${CONFIG_TXT}" ]; then
	echo "ERROR: ${CONFIG_TXT} not found" >&2
	exit 1
fi

# Enable I2C1 and SPI0 following official Raspberry Pi OS config.txt convention
if grep -q '^#\?dtparam=i2c_arm=' "${CONFIG_TXT}"; then
	sed -i 's/^#\?dtparam=i2c_arm=.*/dtparam=i2c_arm=on/' "${CONFIG_TXT}"
else
	echo "dtparam=i2c_arm=on" >> "${CONFIG_TXT}"
fi

if grep -q '^#\?dtparam=spi=' "${CONFIG_TXT}"; then
	sed -i 's/^#\?dtparam=spi=.*/dtparam=spi=on/' "${CONFIG_TXT}"
else
	echo "dtparam=spi=on" >> "${CONFIG_TXT}"
fi

# Clean legacy marker block if present from an earlier build cache
sed -i '/^# >>> EDATEC-CM5-OCTO BEGIN >>>$/,/^# <<< EDATEC-CM5-OCTO END <<<$/d' "${CONFIG_TXT}"
sed -i -e :a -e '/^\n*$/{$d;N;ba' -e '}' "${CONFIG_TXT}"

if ! grep -q '^dtoverlay=axs5106l-i2c3' "${CONFIG_TXT}"; then
	if ! grep -q '^\[all\]' "${CONFIG_TXT}"; then
		printf '\n[all]\n' >> "${CONFIG_TXT}"
	fi
	cat files/config.txt.snippet >> "${CONFIG_TXT}"
fi

# 4. Install desktop HDMI-primary & SPI-mirror configs into /etc/skel and FIRST_USER_NAME home
TARGET_USER="${FIRST_USER_NAME:-pi}"

install_desktop_configs() {
	local base_dir="$1"
	install -d -m 755 "${base_dir}/.config/wf-panel-pi"
	install -d -m 755 "${base_dir}/.config/kanshi"

	local wf_ini="${base_dir}/.config/wf-panel-pi/wf-panel-pi.ini"
	if [ -f "${wf_ini}" ]; then
		if grep -q '^monitor=' "${wf_ini}"; then
			sed -i 's/^monitor=.*/monitor=HDMI-A-1/' "${wf_ini}"
		elif grep -q '^\[panel\]' "${wf_ini}"; then
			sed -i '/^\[panel\]/a monitor=HDMI-A-1' "${wf_ini}"
		else
			cat files/wf-panel-pi.ini >> "${wf_ini}"
		fi
	else
		install -m 644 files/wf-panel-pi.ini "${wf_ini}"
	fi

	install -m 644 files/kanshi-config "${base_dir}/.config/kanshi/config"
}

install_desktop_configs "${ROOTFS_DIR}/etc/skel"
if [ -d "${ROOTFS_DIR}/home/${TARGET_USER}" ]; then
	install_desktop_configs "${ROOTFS_DIR}/home/${TARGET_USER}"
fi
