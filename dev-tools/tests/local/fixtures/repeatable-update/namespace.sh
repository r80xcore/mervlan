#!/bin/sh
set -eu
root=$1 engine=$2
shift 2
fs=$root/chroot
mkdir "$fs"
mount --make-rprivate /
mount -t tmpfs tmpfs "$fs"
mkdir -p "$fs"/usr/bin "$fs"/usr/sbin "$fs"/usr/lib "$fs"/usr/lib64
for entry in etc dev proc tmp jffs www qualification; do mkdir -p "$fs/$entry"; done
mount --bind /usr/bin "$fs/usr/bin"
mount -o remount,bind,ro "$fs/usr/bin"
mount --bind /usr/lib "$fs/usr/lib"
mount -o remount,bind,ro "$fs/usr/lib"
mount --bind /usr/lib64 "$fs/usr/lib64"
mount -o remount,bind,ro "$fs/usr/lib64"
mount --bind /etc "$fs/etc"
mount -o remount,bind,ro "$fs/etc"
mount -t proc proc "$fs/proc"
mount -t tmpfs -o mode=755 tmpfs "$fs/dev"
touch "$fs/dev/null" "$fs/dev/urandom" "$fs/dev/zero"
mount --bind /dev/null "$fs/dev/null"
mount --bind /dev/urandom "$fs/dev/urandom"
mount --bind /dev/zero "$fs/dev/zero"
mount -t tmpfs tmpfs "$fs/tmp"
mkdir -p "$root/tmp/mervlan_tmp" "$fs/tmp/mervlan_tmp"
mount --bind "$root/tmp/mervlan_tmp" "$fs/tmp/mervlan_tmp"
mount --bind "$root/jffs" "$fs/jffs"
mount --bind "$root/www" "$fs/www"
mount --bind "$root" "$fs/qualification"
mount -o remount,bind,ro "$fs/qualification"
ln -s usr/bin "$fs/bin"
ln -s usr/sbin "$fs/sbin"
ln -s usr/lib "$fs/lib"
ln -s usr/lib64 "$fs/lib64"
for name in cru nvram ebtables helper.sh; do cp "$root/bin/$name" "$fs/usr/sbin/$name"; done
if [ "$engine" = ash ]; then mount --bind /usr/bin/busybox "$fs/usr/bin/dash"; fi
exec chroot "$fs" "$@"
