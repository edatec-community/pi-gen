#!/bin/bash -e

rm -f "${ROOTFS_DIR}/etc/apt/apt.conf.d/51cache"
rm -f "${ROOTFS_DIR}/etc/apt/sources.list.d/00-temp.list"
find "${ROOTFS_DIR}/var/lib/apt/lists/" -type f -delete
on_chroot << EOF
apt-get -o Acquire::http::Proxy="${APT_PROXY:-DIRECT}" -o Acquire::Retries=3 update
apt-get -o Acquire::http::Proxy="${APT_PROXY:-DIRECT}" -o Acquire::Retries=3 -y dist-upgrade --auto-remove --purge
apt-get clean
EOF
