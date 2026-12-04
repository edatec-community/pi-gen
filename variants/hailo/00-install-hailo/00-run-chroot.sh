#!/bin/bash -e
# The driver postinst builds the module and then tries to reload it.
# Let the target hardware load it when the image boots.
shim_dir=$(mktemp -d /tmp/hailo-image.XXXXXX)
trap 'rm -rf "$shim_dir"' EXIT
cat > "$shim_dir/modprobe" <<'SHIM'
#!/bin/sh
for argument do
    [ "$argument" = hailo_pci ] && exit 0
done
exec /usr/sbin/modprobe "$@"
SHIM
chmod 755 "$shim_dir/modprobe"
PATH="$shim_dir:$PATH" apt-get -o Acquire::Retries=3 install -y hailo-all
for kernel in /lib/modules/*; do
    [ -e "$kernel/build/Makefile" ] || continue
    version=${kernel##*/}
    dkms autoinstall -k "$version"
    modinfo -k "$version" -F filename hailo_pci
done
test -e /lib/firmware/hailo/hailo8_fw.bin
