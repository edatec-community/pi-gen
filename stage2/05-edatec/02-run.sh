#!/bin/bash -e

on_chroot << EOF
chown -R pi:pi /home/pi/

sed -i '/pam_unix\.so obscure yescrypt/ s/obscure yescrypt/sha512 shadow try_first_pass/' /etc/pam.d/common-password

if ! grep -qE "^password[[:space:]]+.*requisite.*[[:space:]]+pam_pwquality.so" /etc/pam.d/common-password; then
    sed -i '/pam_unix.so sha512 shadow try_first_pass/i password	requisite			pam_pwquality.so minlen=8 retry=3 lcredit=-1 dcredit=-1 dictcheck=0' /etc/pam.d/common-password
fi

sed -i 's/^\(ENCRYPT_METHOD[[:space:]]\+\)YESCRYPT/\1SHA512/' /etc/login.defs
if ! grep -qE "^PASS_MIN_LEN 8" /etc/login.defs; then
    sed -i '/ENCRYPT_METHOD SHA512/i PASS_MIN_LEN 8' /etc/login.defs
fi

echo 'network: {config: disabled}' | tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
EOF
