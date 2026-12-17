#!/bin/bash -e

bsp_version="1.0.6"
install -m 755 files/ed-bsp-config_${bsp_version}_all.deb ${ROOTFS_DIR}/tmp

on_chroot << EOF
apt install -y /tmp/ed-bsp-config_${bsp_version}_all.deb
EOF

if [ -n "$PRODUCT" ];then
    echo "Model: ${PRODUCT}"
    on_chroot << EOF
if [ -n "${APT_PROXY}" ];then
    export http_proxy=${APT_PROXY}
    export https_proxy=${APT_PROXY}
fi
ed-config-order -y "$PRODUCT"
EOF
fi
