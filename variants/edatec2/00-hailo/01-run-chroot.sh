#!/bin/bash -e
# The driver postinst builds the module and then tries to reload it.
# Let the target hardware load it when the image boots.

if [ "${HAILO:-0}" -eq "0" ];then
    echo "Hailo is not required."
    exit 0
fi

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
PATH="$shim_dir:$PATH" apt-get -o Acquire::Retries=3 install -y --no-install-recommends hailo-all

pushd /usr/src/hailort-pcie-driver/linux/pcie
for kernel in /lib/modules/*; do
    [ -e "$kernel/build/Makefile" ] || continue
    version=${kernel##*/}
    echo "Running ${version}"
    make clean
    make kernelver=${version} all

    make kernelver=${version} install
    depmod -a ${version}
    modinfo -k "${version}" -F filename hailo_pci
done
popd
test -e /lib/firmware/hailo/hailo8_fw.bin
