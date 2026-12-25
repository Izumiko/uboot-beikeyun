#!/bin/bash
set -euo pipefail

UBOOT_VER="v2026.10"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "UBOOT_VER=${UBOOT_VER}" >> "${GITHUB_ENV}"
fi

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "${ROOT}"

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  SUDO="sudo"
fi

# Prepare compile environment (Ubuntu 24.04+)
${SUDO} apt-get update
${SUDO} env DEBIAN_FRONTEND=noninteractive apt-get install -y \
  bc bison build-essential device-tree-compiler flex \
  gcc-aarch64-linux-gnu libgnutls28-dev libpython3-dev libssl-dev \
  python3 python3-dev python3-pyelftools python3-setuptools swig uuid-dev wget

# Fetch upstream U-Boot and Rockchip rkbin
rm -rf u-boot rkbin output
wget -O uboot.tar.gz "https://github.com/u-boot/u-boot/archive/refs/tags/${UBOOT_VER}.tar.gz"
wget -O rkbin.tar.gz "https://github.com/rockchip-linux/rkbin/archive/refs/heads/master.tar.gz"
tar xzf uboot.tar.gz && mv u-boot-* u-boot
tar xzf rkbin.tar.gz && mv rkbin-* rkbin
rm -f uboot.tar.gz rkbin.tar.gz

# Locate RK3328 DDR TPL and BL31 binaries from rkbin
DDR_REL="$(grep -m1 '^FlashData=' rkbin/RKBOOT/RK3328MINIALL.ini | cut -d'=' -f2 | tr -d '\r')"
BL31_REL="$(awk '/^\[BL31_OPTION\]/{f=1} f && /^PATH=/{sub(/^PATH=/,""); print; exit}' rkbin/RKTRUST/RK3328TRUST.ini | tr -d '\r')"
ROCKCHIP_TPL="${ROOT}/rkbin/${DDR_REL}"
BL31="${ROOT}/rkbin/${BL31_REL}"

test -f "${ROCKCHIP_TPL}" || { echo "Missing DDR TPL: ${ROCKCHIP_TPL}" >&2; exit 1; }
test -f "${BL31}" || { echo "Missing BL31: ${BL31}" >&2; exit 1; }
echo "Using ROCKCHIP_TPL=${ROCKCHIP_TPL}"
echo "Using BL31=${BL31}"

# Apply Beikeyun board files and RK3328 reset fix
cd "${ROOT}/u-boot"
patch -p1 < "${ROOT}/patches/rk3328-make-wdt-and-tsadc-trigger-a-first-global-reset.patch"
cp "${ROOT}/patches/rk3328-beikeyun.dts" arch/arm/dts/rk3328-beikeyun.dts
cp "${ROOT}/patches/rk3328-beikeyun-u-boot.dtsi" arch/arm/dts/rk3328-beikeyun-u-boot.dtsi
cp "${ROOT}/patches/beikeyun-rk3328_defconfig" configs/beikeyun-rk3328_defconfig

# Build U-Boot with binman (External DDR TPL + Mainline SPL + BL31 + U-Boot Proper)
make CROSS_COMPILE=aarch64-linux-gnu- beikeyun-rk3328_defconfig
make CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" \
  ROCKCHIP_TPL="${ROCKCHIP_TPL}" \
  BL31="${BL31}"

# Package release artifacts
mkdir -p "${ROOT}/output"
cp idbloader.img u-boot.itb u-boot-rockchip.bin "${ROOT}/output/"
cd "${ROOT}/output"
tar czf "${ROOT}/uboot-${UBOOT_VER}.tar.gz" idbloader.img u-boot.itb u-boot-rockchip.bin
