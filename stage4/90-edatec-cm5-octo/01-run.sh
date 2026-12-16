#!/bin/bash -e

TARGET_KVER="6.18.65+rpt-rpi-2712"
TARGET_USER="${FIRST_USER_NAME:-pi}"

on_chroot << EOF
set -e

# 1. Refresh module dependencies and validate prebuilt axs5106l driver
depmod -a "${TARGET_KVER}"
if ! modinfo -k "${TARGET_KVER}" axs5106l >/dev/null 2>&1; then
	echo "ERROR: axs5106l kernel module validation failed for ${TARGET_KVER}" >&2
	exit 1
fi

# 2. Ensure graphical desktop target and user config ownership
systemctl set-default graphical.target

if id "${TARGET_USER}" >/dev/null 2>&1 && [ -d "/home/${TARGET_USER}/.config" ]; then
	chown -R "${TARGET_USER}:${TARGET_USER}" "/home/${TARGET_USER}/.config"
fi
EOF
