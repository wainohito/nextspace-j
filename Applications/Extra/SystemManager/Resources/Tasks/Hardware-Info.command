#!/bin/sh

if command -v inxi >/dev/null 2>&1 ;then
  inxi -Fxz
else
  echo "=== CPU ==="
  lscpu
  echo ""
  echo "=== Memory ==="
  free -h
  echo ""
  echo "=== Disks ==="
  lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS
  echo ""
  echo "=== USB devices ==="
  lsusb
fi
echo ""
echo "=== PCI devices ==="
lspci -v
