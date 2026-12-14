#!/bin/bash
# ==============================================================================
# archx — Custom 100% UEFI Arch Linux Live ISO Builder (mkarchiso)
# Builds a bootable UEFI ISO with archx + lib/ baked in and auto-started on tty1
# Run inside Arch Linux (or WSL2 archlinux): sudo ./build-iso.sh
# ==============================================================================
set -euo pipefail

if [ "$(id -u)" != "0" ]; then
	echo "ERREUR : Ce script doit être exécuté en root (sudo ./build-iso.sh)."
	exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${1:-${SCRIPT_DIR}/out}"
BUILD_BASE="/tmp/archx-iso-build"
PROFILE_DIR="${BUILD_BASE}/profile"
WORK_DIR="${BUILD_BASE}/work"
STAGE_OUT="${BUILD_BASE}/out"

echo "=============================================================================="
echo " ARCHX — GÉNÉRATION DE L'ISO LIVE ARCH LINUX 100% UEFI"
echo "=============================================================================="
echo " - Sources archx : ${SCRIPT_DIR}"
echo " - Sortie ISO    : ${OUT_DIR}"
echo "=============================================================================="

# 0. Verify Bash syntax of all scripts before building ISO
echo ">>> [0/5] Vérification syntaxique (bash -n) de tous les scripts archx..."
for s in "${SCRIPT_DIR}/archx" "${SCRIPT_DIR}/build-iso.sh" "${SCRIPT_DIR}/lib/"*.sh; do
	bash -n "${s}"
	echo "  [OK] $(basename "${s}")"
done

# 1. Ensure archiso & dependencies are installed (full sync -Syu to prevent partial-upgrade conflicts)
if ! command -v mkarchiso >/dev/null 2>&1; then
	echo ">>> [1/5] Mise à jour Arch Linux et installation d'archiso..."
	pacman -Sy --needed --noconfirm archlinux-keyring || true
	pacman -Syu --needed --noconfirm archiso squashfs-tools dosfstools mtools libisoburn
else
	echo ">>> [1/5] archiso déjà installé ($(pacman -Q archiso 2>/dev/null || echo ok))."
fi

# 2. Prepare clean native ext4 build workspace (critical for WSL2 performance & symlinks)
echo ">>> [2/5] Préparation du profil releng dans ${PROFILE_DIR}..."
rm -rf "${BUILD_BASE}"
mkdir -p "${WORK_DIR}" "${STAGE_OUT}" "${OUT_DIR}"
cp -r /usr/share/archiso/configs/releng "${PROFILE_DIR}"

# 3. Customize profiledef.sh (100% UEFI, branding, permissions)
echo ">>> [3/5] Personnalisation du profil (100% UEFI, paquets, clavier FR AZERTY, autostart archx)..."
sed -i 's/^iso_name=.*/iso_name="archx-uefi"/' "${PROFILE_DIR}/profiledef.sh"
sed -i 's/^iso_label=.*/iso_label="ARCHX_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"/' "${PROFILE_DIR}/profiledef.sh"
sed -i 's|^iso_publisher=.*|iso_publisher="archx <https://github.com/opentux/archfi-modernized>"|' "${PROFILE_DIR}/profiledef.sh"
sed -i 's|^iso_application=.*|iso_application="archx 100% UEFI Arch / CachyOS Installer"|' "${PROFILE_DIR}/profiledef.sh"

# 100% UEFI bootmode only (remove Legacy BIOS syslinux cleanly)
sed -i "/^bootmodes=(/,/)/c\\bootmodes=('uefi.systemd-boot')" "${PROFILE_DIR}/profiledef.sh"
rm -rf "${PROFILE_DIR}/syslinux"

# Fast & compact ZSTD squashfs compression for rapid builds and fast Live ISO boot
sed -i "s|^airootfs_image_tool_options=.*|airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '12' '-b' '1M')|" "${PROFILE_DIR}/profiledef.sh"

# Add executable permissions for baked-in archx scripts
sed -i '/^file_permissions=(/a \  ["/usr/local/bin/archx"]="0:0:755"' "${PROFILE_DIR}/profiledef.sh"

# Add required packages directly into ISO packages.x86_64
for pkg in dialog git fastfetch htop btop reflector wireless-regdb efibootmgr btrfs-progs dosfstools gptfdisk parted arch-install-scripts pciutils usbutils; do
	if ! grep -qx "${pkg}" "${PROFILE_DIR}/packages.x86_64"; then
		echo "${pkg}" >> "${PROFILE_DIR}/packages.x86_64"
	fi
done

# 4. Bake archx + lib/ + assets/ + presets + FR AZERTY + pre-compiled fr_FR.UTF-8 + tty1 autostart into airootfs
AIROOTFS="${PROFILE_DIR}/airootfs"
mkdir -p "${AIROOTFS}/usr/local/bin" \
         "${AIROOTFS}/usr/local/lib/archx" \
         "${AIROOTFS}/usr/local/share/archx/assets" \
         "${AIROOTFS}/etc/conf.d" \
         "${AIROOTFS}/etc/pacman.d/hooks" \
         "${AIROOTFS}/root"

cp -f "${SCRIPT_DIR}/archx" "${AIROOTFS}/usr/local/bin/archx"
cp -f "${SCRIPT_DIR}/lib/"*.sh "${AIROOTFS}/usr/local/lib/archx/"
if [ -d "${SCRIPT_DIR}/assets" ]; then
	cp -rf "${SCRIPT_DIR}/assets/"* "${AIROOTFS}/usr/local/share/archx/assets/"
fi
if [ -f "${SCRIPT_DIR}/archx-preset.conf" ]; then
	echo "  -> Preset détecté (${SCRIPT_DIR}/archx-preset.conf) : embarqué dans /root/archx-preset.conf"
	cp -f "${SCRIPT_DIR}/archx-preset.conf" "${AIROOTFS}/root/archx-preset.conf"
	sed -i 's/\r$//' "${AIROOTFS}/root/archx-preset.conf"
	chmod 600 "${AIROOTFS}/root/archx-preset.conf"
	sed -i '/^file_permissions=(/a \  ["/root/archx-preset.conf"]="0:0:600"' "${PROFILE_DIR}/profiledef.sh"
fi
if [ -d "${SCRIPT_DIR}/presets" ]; then
	shopt -s nullglob
	preset_list=("${SCRIPT_DIR}/presets/"*.conf)
	shopt -u nullglob
	if [ "${#preset_list[@]}" -gt 0 ]; then
		mkdir -p "${AIROOTFS}/root/presets"
		for pf in "${preset_list[@]}"; do
			pbase=$(basename "${pf}")
			echo "  -> Multi-preset détecté (presets/${pbase}) : embarqué dans /root/presets/${pbase}"
			cp -f "${pf}" "${AIROOTFS}/root/presets/${pbase}"
			sed -i 's/\r$//' "${AIROOTFS}/root/presets/${pbase}"
			chmod 600 "${AIROOTFS}/root/presets/${pbase}"
			sed -i "/^file_permissions=(/a \\  [\"/root/presets/${pbase}\"]=\"0:0:600\"" "${PROFILE_DIR}/profiledef.sh"
		done
	fi
fi
chmod 755 "${AIROOTFS}/usr/local/bin/archx" "${AIROOTFS}/usr/local/lib/archx/"*.sh

# Ensure Unix LF line endings inside airootfs copies
sed -i 's/\r$//' "${AIROOTFS}/usr/local/bin/archx" "${AIROOTFS}/usr/local/lib/archx/"*.sh

# Pre-compile fr_FR.UTF-8 & en_US.UTF-8 locales DURING mkarchiso build (instant accents at boot!)
cat << 'EOF' > "${AIROOTFS}/etc/pacman.d/hooks/90-archx-locale-gen.hook"
[Trigger]
Operation = Install
Type = Package
Target = glibc

[Action]
Description = Pre-generating fr_FR.UTF-8 & en_US.UTF-8 locales for archx Live ISO...
When = PostTransaction
Exec = /bin/sh -c 'sed -i "s/^#\\(fr_FR\\.UTF-8 UTF-8\\)/\\1/; s/^#\\(en_US\\.UTF-8 UTF-8\\)/\\1/" /etc/locale.gen && /usr/bin/locale-gen'
EOF

# Pre-configure French AZERTY console, UTF-8 font (eurlatgr for full French accents & dialog frames) & Wi-Fi FR regdom right from boot
cat << 'EOF' > "${AIROOTFS}/etc/vconsole.conf"
KEYMAP=fr
FONT=eurlatgr
EOF

cat << 'EOF' > "${AIROOTFS}/etc/locale.conf"
LANG=fr_FR.UTF-8
EOF

cat << 'EOF' > "${AIROOTFS}/etc/locale.gen"
fr_FR.UTF-8 UTF-8
en_US.UTF-8 UTF-8
EOF

cat << 'EOF' > "${AIROOTFS}/etc/conf.d/wireless-regdom"
WIRELESS_REGDOM="FR"
EOF

# Custom MOTD banner
cat << 'EOF' > "${AIROOTFS}/etc/motd"

================================================================================
  archx — Live ISO Arch / CachyOS 100% UEFI (Clavier AZERTY FR actif)
================================================================================
  Commandes rapides (archx est déjà pré-installé dans cette ISO) :
    • archx                       -> Menu principal (Guidé ou Stellaris)
    • archx --stellaris-gnome     -> Full Auto TUXEDO Stellaris (GNOME Wayland)
    • archx --stellaris-plasma    -> Full Auto TUXEDO Stellaris (KDE Plasma 6)
    • archx --stellaris-cinnamon  -> Full Auto TUXEDO Stellaris (Cinnamon Wayland)
    • archx --stellaris-cosmic    -> Full Auto TUXEDO Stellaris (COSMIC Wayland)
    • archx --chroot              -> Mode secours (monter Arch Btrfs/LUKS/ESP & chroot)
    • iwctl                       -> Connexion Wi-Fi manuelle si besoin
================================================================================

EOF

# Auto-launch archx once on tty1 after boot (tty2/tty3 stay pure root shells)
cat << 'EOF' > "${AIROOTFS}/root/.zprofile"
if [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ -z "${ARCHX_AUTOSTARTED:-}" ]; then
	export ARCHX_AUTOSTARTED=1
	loadkeys fr 2>/dev/null || true
	setfont eurlatgr 2>/dev/null || true
	if ! locale -a 2>/dev/null | grep -qi '^fr_FR\.utf'; then
		locale-gen >/dev/null 2>&1 || true
	fi
	export LANG=fr_FR.UTF-8
	export LC_ALL=fr_FR.UTF-8
	archx
fi
EOF
cp -f "${AIROOTFS}/root/.zprofile" "${AIROOTFS}/root/.bash_profile"

# Clean UEFI boot menu title (systemd-boot on ISO)
if [ -d "${PROFILE_DIR}/efiboot/loader/entries" ]; then
	for entry in "${PROFILE_DIR}/efiboot/loader/entries/"*.conf; do
		[ -f "${entry}" ] && sed -i 's/^title.*/title   archx — Arch Linux Live 100% UEFI (FR)/' "${entry}"
	done
fi

# 5. Build ISO with mkarchiso
echo ">>> [4/5] Construction de l'ISO avec mkarchiso (cela prend généralement 4 à 8 minutes)..."
mkarchiso -v -w "${WORK_DIR}" -o "${STAGE_OUT}" "${PROFILE_DIR}"

echo ">>> [5/5] Suppression des anciennes ISO, copie de la nouvelle vers ${OUT_DIR} et nettoyage..."
rm -f "${OUT_DIR}"/*.iso
cp -fv "${STAGE_OUT}"/*.iso "${OUT_DIR}/"
rm -rf "${BUILD_BASE}"

echo ""
echo "=============================================================================="
echo " ISO ARCHX CONSTRUITE AVEC SUCCÈS !"
ls -lh "${OUT_DIR}"/*.iso
echo "=============================================================================="
