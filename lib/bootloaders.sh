#!/bin/bash
# ==============================================================================
# archx — 100% UEFI Bootloader Engine (GRUB EFI, rEFInd, Limine, systemd-boot)
# Shared by Guided Semi-Auto mode and Full-Auto Stellaris profiles
# ==============================================================================

detect_extra_kernel_params_mnt(){
	local kparams=""
	if [ -f "/mnt/etc/plymouth/plymouthd.conf" ] || arch-chroot /mnt pacman -Q plymouth &>/dev/null; then
		kparams="quiet splash"
	fi
	if arch-chroot /mnt pacman -Q nvidia &>/dev/null || arch-chroot /mnt pacman -Q nvidia-open &>/dev/null || \
	   arch-chroot /mnt pacman -Q nvidia-dkms &>/dev/null || arch-chroot /mnt pacman -Q nvidia-open-dkms &>/dev/null || \
	   arch-chroot /mnt pacman -Q nvidia-580xx-dkms &>/dev/null || arch-chroot /mnt pacman -Q linux-cachyos-nvidia-open &>/dev/null || \
	   find /mnt/usr/lib/modules -name "nvidia.ko*" 2>/dev/null | grep -q "nvidia"; then
		kparams="${kparams:+${kparams} }nvidia-drm.modeset=1 nvidia-drm.fbdev=1"
	fi
	echo "${kparams}"
}

set_uefi_boot_first(){
	local bl_type="${1:-grub}"
	[ -d /sys/firmware/efi/efivars ] || return 0

	local efi_cmd=""
	if command -v efibootmgr >/dev/null 2>&1; then
		efi_cmd="efibootmgr"
	elif arch-chroot /mnt command -v efibootmgr >/dev/null 2>&1; then
		efi_cmd="arch-chroot /mnt efibootmgr"
	else
		echo "Avertissement : efibootmgr introuvable — ordre de démarrage UEFI inchangé."
		return 0
	fi

	local esp_partuuid=""
	if [ -n "${bootdev:-}" ]; then
		esp_partuuid=$(blkid -s PARTUUID -o value "${bootdev}" 2>/dev/null | tr '[:upper:]' '[:lower:]')
	fi

	local loader_pat="" label_pat="" fallback_label="" fallback_loader=""
	case "${bl_type}" in
		"refind")
			loader_pat='refind_x64\.efi'
			label_pat='rEFInd'
			fallback_label="rEFInd Boot Manager"
			fallback_loader='\EFI\refind\refind_x64.efi'
		;;
		"grub")
			loader_pat='grubx64\.efi'
			label_pat='GRUB'
			fallback_label="GRUB"
			fallback_loader='\EFI\GRUB\grubx64.efi'
		;;
		"limine")
			loader_pat='limine[\\/]+BOOTX64\.EFI'
			label_pat='Limine'
			fallback_label="Arch Linux (Limine)"
			fallback_loader='\EFI\limine\BOOTX64.EFI'
		;;
		"systemd-boot")
			loader_pat='systemd-bootx64\.efi'
			label_pat='Linux Boot Manager'
			fallback_label="Linux Boot Manager"
			fallback_loader='\EFI\systemd\systemd-bootx64.efi'
		;;
		*)
			return 0
		;;
	esac

	local efi_dump boot_id=""
	efi_dump=$(${efi_cmd} -v 2>/dev/null || true)

	# 1. Exact match: target ESP PARTUUID + bootloader EFI binary path (handles multi-disk / dual-ESP setups)
	if [ -n "${esp_partuuid}" ]; then
		boot_id=$(echo "${efi_dump}" | grep -i "${esp_partuuid}" | grep -iE "${loader_pat}" | tail -n 1 | sed -nE 's/^Boot([0-9A-Fa-f]{4})\*?.*/\1/p')
	fi

	# 2. If no NVRAM entry points to our ESP yet (e.g. refind-install skipped inside chroot), create one cleanly
	if [ -z "${boot_id}" ] && [ -n "${bootdev:-}" ] && [ -n "${fallback_loader}" ]; then
		local boot_disk boot_partnum
		boot_disk=$(get_parent_disk "${bootdev}")
		boot_partnum=$(lsblk -no PARTN "${bootdev}" 2>/dev/null | head -n 1)
		[ -z "${boot_partnum}" ] && boot_partnum="1"
		${efi_cmd} --create --disk "${boot_disk}" --part "${boot_partnum}" \
			--label "${fallback_label}" --loader "${fallback_loader}" --unicode >/dev/null 2>&1 || true
		efi_dump=$(${efi_cmd} -v 2>/dev/null || true)
		if [ -n "${esp_partuuid}" ]; then
			boot_id=$(echo "${efi_dump}" | grep -i "${esp_partuuid}" | grep -iE "${loader_pat}" | tail -n 1 | sed -nE 's/^Boot([0-9A-Fa-f]{4})\*?.*/\1/p')
		fi
	fi

	# 3. Fallback match by loader binary path, then by entry label
	if [ -z "${boot_id}" ]; then
		boot_id=$(echo "${efi_dump}" | grep -iE "${loader_pat}" | tail -n 1 | sed -nE 's/^Boot([0-9A-Fa-f]{4})\*?.*/\1/p')
	fi
	if [ -z "${boot_id}" ]; then
		boot_id=$(echo "${efi_dump}" | grep -iE "${label_pat}" | tail -n 1 | sed -nE 's/^Boot([0-9A-Fa-f]{4})\*?.*/\1/p')
	fi

	if [ -z "${boot_id}" ]; then
		echo "Avertissement : Impossible de localiser l'entrée UEFI NVRAM pour ${bl_type}."
		return 0
	fi

	# Place the newly installed bootloader first in BootOrder while preserving all other entries (Windows, etc.)
	local cur_order rest_order new_orde
	cur_order=$(echo "${efi_dump}" | sed -nE 's/^BootOrder:[[:space:]]*([0-9A-Fa-f,]+).*/\1/p' | head -n 1)
	rest_order=$(echo "${cur_order}" | tr ',' '\n' | grep -ivx "${boot_id}" | paste -sd',' -)
	if [ -n "${rest_order}" ]; then
		new_order="${boot_id},${rest_order}"
	else
		new_order="${boot_id}"
	fi

	echo "Priorisation UEFI NVRAM : Boot${boot_id} (${bl_type}) placé en position #1 (BootOrder=${new_order}) + BootNext..."
	${efi_cmd} -o "${new_order}" >/dev/null || true
	${efi_cmd} -n "${boot_id}" >/dev/null || true
}

install_uefi_fallback_loader(){
	local bl_type="${1:-grub}"
	local esp_efi="/mnt/boot/EFI"
	[ -d "${esp_efi}" ] || return 0

	# Safety guard: never overwrite \EFI\BOOT\BOOTX64.EFI on a shared Windows or macOS ESP
	if find "${esp_efi}" -maxdepth 1 \( -iname 'Microsoft' -o -iname 'Apple' \) 2>/dev/null | grep -q .; then
		echo "ESP partagée (Windows/macOS détecté) : fallback \\EFI\\BOOT\\BOOTX64.EFI ignoré par sécurité."
		return 0
	fi

	mkdir -p "${esp_efi}/BOOT"
	case "${bl_type}" in
		"refind")
			if [ -f "${esp_efi}/refind/refind_x64.efi" ]; then
				echo "Installation du fallback UEFI rEFInd (\\EFI\\BOOT\\BOOTX64.EFI) sur ESP Linux dédiée..."
				# Mirror refind directory (refind.conf, icons, drivers_x64, OLED theme) so fallback boot looks identical
				cp -rf "${esp_efi}/refind/." "${esp_efi}/BOOT/" 2>/dev/null || true
				mv -f "${esp_efi}/BOOT/refind_x64.efi" "${esp_efi}/BOOT/BOOTX64.EFI"
				# Prevent fallback rEFInd from listing EFI/refind/refind_x64.efi as a duplicate menu icon
				if [ -f "${esp_efi}/BOOT/refind.conf" ]; then
					if grep -Eq '^[[:space:]]*dont_scan_dirs[[:space:]]+' "${esp_efi}/BOOT/refind.conf"; then
						grep -q 'EFI/refind' "${esp_efi}/BOOT/refind.conf" || \
							sed -i -E 's|^([[:space:]]*dont_scan_dirs[[:space:]]+)|\1EFI/refind, |' "${esp_efi}/BOOT/refind.conf"
					else
						printf '\ndont_scan_dirs +,EFI/refind\n' >> "${esp_efi}/BOOT/refind.conf"
					fi
				fi
			fi
		;;
		"grub")
			if [ -f "${esp_efi}/GRUB/grubx64.efi" ]; then
				echo "Installation du fallback UEFI GRUB (\\EFI\\BOOT\\BOOTX64.EFI) sur ESP Linux dédiée..."
				cp -f "${esp_efi}/GRUB/grubx64.efi" "${esp_efi}/BOOT/BOOTX64.EFI"
			fi
		;;
		"limine")
			if [ -f "${esp_efi}/limine/BOOTX64.EFI" ]; then
				echo "Installation du fallback UEFI Limine (\\EFI\\BOOT\\BOOTX64.EFI) sur ESP Linux dédiée..."
				cp -f "${esp_efi}/limine/BOOTX64.EFI" "${esp_efi}/BOOT/BOOTX64.EFI"
			fi
		;;
		"systemd-boot")
			# bootctl install already deploys /boot/EFI/BOOT/BOOTX64.EFI natively
			return 0
		;;
	esac
}

install_bootloader_uefi(){
	local bl_type="${1:-grub}"
	local custom_kparams="${2:-}"
	local branding="${3:-Arch Linux (UEFI)}"
	local set_efi_default="${4:-1}"

	local extra_kparams="${custom_kparams}"
	if [ -z "${extra_kparams}" ]; then
		extra_kparams=$(detect_extra_kernel_params_mnt)
	fi

	local partuuid rootuuid
	partuuid=$(blkid -s PARTUUID -o value "${realrootdev}" 2>/dev/null)
	rootuuid=$(blkid -s UUID -o value "${realrootdev}" 2>/dev/null)

	local installed_vmlinuz kfile kname
	installed_vmlinuz=$(ls /mnt/boot/vmlinuz-* 2>/dev/null | head -n 1)
	if [ -n "${installed_vmlinuz}" ]; then
		kfile=$(basename "${installed_vmlinuz}")
		kname="${kfile#vmlinuz-}"
	else
		kfile="vmlinuz-linux"
		kname="linux"
	fi

	local ucode_img=""
	if [ -f "/mnt/boot/intel-ucode.img" ]; then
		ucode_img="intel-ucode.img"
	elif [ -f "/mnt/boot/amd-ucode.img" ]; then
		ucode_img="amd-ucode.img"
	fi

	local bootoptions_base="rw"
	if [ "${luksroot:-0}" = "1" ]; then
		local cid="${luksrootuuid:-${rootuuid}}"
		bootoptions_base="rd.luks.name=${cid}=root cryptdevice=UUID=${cid}:root root=/dev/mapper/root ${bootoptions_base}"
	else
		bootoptions_base="root=PARTUUID=${partuuid} ${bootoptions_base}"
	fi
	# Ensure LUKS hook is present in mkinitcpio.conf (safety net when Guided mode skips CachyOS tweaks)
	if { [ "${luksroot:-0}" = "1" ] || [ "${luksdrive:-0}" = "1" ]; } && [ -f /mnt/etc/mkinitcpio.conf ]; then
		if ! grep -Eq '^HOOKS=.*(sd-encrypt|encrypt)' /mnt/etc/mkinitcpio.conf; then
			if grep -Eq '^HOOKS=.*systemd' /mnt/etc/mkinitcpio.conf; then
				sed -i 's/\(^HOOKS=.*block\)/\1 sd-encrypt/' /mnt/etc/mkinitcpio.conf
			else
				sed -i 's/\(^HOOKS=.*block\)/\1 encrypt/' /mnt/etc/mkinitcpio.conf
			fi
			arch-chroot /mnt mkinitcpio -P
		fi
	fi
	local root_fstype
	root_fstype=$(blkid -s TYPE -o value "${rootdev:-${realrootdev}}" 2>/dev/null || true)
	if [ "${root_fstype}" = "btrfs" ]; then
		bootoptions_base="${bootoptions_base} rootfstype=btrfs"
	fi
	if [ "${btrfs_root_subvols:-0}" = "1" ]; then
		bootoptions_base="${bootoptions_base} rootflags=subvol=@"
	fi

	local bootoptions="${bootoptions_base}"
	if [ -n "${extra_kparams}" ]; then
		bootoptions="${bootoptions} ${extra_kparams}"
	fi

	# Keep Fallback boot options verbose (strip silent-boot params so errors remain visible when debugging)
	local fallback_kparams
	fallback_kparams=$(echo "${extra_kparams}" | sed -E 's/\b(quiet|splash|loglevel=0|rd\.udev\.log_level=0|systemd\.show_status=false|vt\.global_cursor_default=0)\b//g; s/  +/ /g; s/^ //; s/ $//')
	local bootoptions_fallback="${bootoptions_base}"
	if [ -n "${fallback_kparams}" ]; then
		bootoptions_fallback="${bootoptions_fallback} ${fallback_kparams}"
	fi

	case "${bl_type}" in
		"systemd-boot")
			echo "Installation de systemd-boot EFI..."
			arch-chroot /mnt bootctl --path=/boot install
			mkdir -p /mnt/boot/loader/entries
			cat << 'EOF' > /mnt/boot/loader/loader.conf
default arch.conf
timeout 3
console-mode max
editor no
EOF
			cat << EOF > /mnt/boot/loader/entries/arch.conf
title   ${branding} (${kname})
linux   /${kfile}
EOF
			[ -n "${ucode_img}" ] && echo "initrd  /${ucode_img}" >> /mnt/boot/loader/entries/arch.conf
			cat << EOF >> /mnt/boot/loader/entries/arch.conf
initrd  /initramfs-${kname}.img
options ${bootoptions}
EOF
			cat << EOF > /mnt/boot/loader/entries/arch-fallback.conf
title   ${branding} (${kname} Fallback)
linux   /${kfile}
EOF
			[ -n "${ucode_img}" ] && echo "initrd  /${ucode_img}" >> /mnt/boot/loader/entries/arch-fallback.conf
			cat << EOF >> /mnt/boot/loader/entries/arch-fallback.conf
initrd  /initramfs-${kname}-fallback.img
options ${bootoptions_fallback}
EOF
		;;

		"refind")
			echo "Installation de rEFInd EFI (+ thème OLED custom, refind.conf optimisé & icône os_arch.png)..."
			arch-chroot /mnt pacman -S --needed --noconfirm refind efibootmgr 2>/dev/null || true
			arch-chroot /mnt refind-install
			local ucode_refind=""
			[ -n "${ucode_img}" ] && ucode_refind="initrd=\\${ucode_img} "
			cat << EOF > /mnt/boot/refind_linux.conf
"${branding} (${kname})"          "${bootoptions} ${ucode_refind}initrd=\\initramfs-${kname}.img"
"${branding} (${kname} Fallback)" "${bootoptions_fallback} ${ucode_refind}initrd=\\initramfs-${kname}-fallback.img"
"${branding} (Terminal)"          "${bootoptions_fallback} ${ucode_refind}initrd=\\initramfs-${kname}.img systemd.unit=multi-user.target"
EOF
			# Add an optional battery-saving submenu entry when AC/Perf params disable NVIDIA D3cold & ASPM
			if [[ "${bootoptions}" == *"nvidia.NVreg_DynamicPowerManagement=0x00"* ]]; then
				local bootoptions_battery
				bootoptions_battery=$(echo "${bootoptions}" | sed -E \
					's/nvidia\.NVreg_DynamicPowerManagement=0x00/nvidia.NVreg_DynamicPowerManagement=0x02/g; s/\b(pcie_aspm=off|nvme_core\.default_ps_max_latency_us=0)\b//g; s/  +/ /g; s/^ //; s/ $//')
				cat << EOF >> /mnt/boot/refind_linux.conf
"${branding} (Nomade / Batterie)" "${bootoptions_battery} ${ucode_refind}initrd=\\initramfs-${kname}.img"
EOF
			fi

			# Deploy custom rEFInd OLED theme, optimized refind.conf, and kernel-matched os_arch.png icon
			if [ -n "${assetsdir}" ] && [ -d "${assetsdir}/refind" ]; then
				mkdir -p /mnt/boot/EFI/refind
				if [ -d "${assetsdir}/refind/refind-theme-oled-me" ]; then
					echo "Déploiement du thème rEFInd OLED personnalisé (/boot/EFI/refind/refind-theme-oled-me)..."
					rm -rf /mnt/boot/EFI/refind/refind-theme-oled-me
					cp -rf "${assetsdir}/refind/refind-theme-oled-me" /mnt/boot/EFI/refind/
				fi
				if [ -f "${assetsdir}/refind/refind.conf" ]; then
					echo "Déploiement de refind.conf optimisé (timeout 3s, scan optimisé, thème OLED)..."
					cp -f "${assetsdir}/refind/refind.conf" /mnt/boot/EFI/refind/refind.conf
				fi
				local custom_icon="${assetsdir}/refind/refind-theme-oled-me/icons/icons_custo/os_arch.png"
				if [ -f "${custom_icon}" ]; then
					for vk in /mnt/boot/vmlinuz-*; do
						if [ -f "${vk}" ]; then
							local vk_name
							vk_name=$(basename "${vk}")
							echo "Application de l'icône os_arch.png -> /boot/${vk_name}.png"
							cp -f "${custom_icon}" "/mnt/boot/${vk_name}.png"
						fi
					done
				fi

				# Persistent Pacman hooks: auto-sync os_arch.png for future kernels & keep refind_x64.efi updated
				mkdir -p /mnt/usr/local/bin /mnt/etc/pacman.d/hooks
				cat << 'EOF' > /mnt/usr/local/bin/archx-refind-sync-icons
#!/bin/bash
ICON="/boot/EFI/refind/refind-theme-oled-me/icons/icons_custo/os_arch.png"
[ -f "${ICON}" ] || exit 0
for vk in /boot/vmlinuz-*; do
	[ -f "${vk}" ] || continue
	vk_name=$(basename "${vk}")
	cp -f "${ICON}" "/boot/${vk_name}.png"
done
EOF
				chmod 755 /mnt/usr/local/bin/archx-refind-sync-icons

				cat << 'EOF' > /mnt/etc/pacman.d/hooks/95-archx-refind-icons.hook
[Trigger]
Operation=Install
Operation=Upgrade
Type=Path
Target=usr/lib/modules/*/vmlinuz

[Action]
Description=Syncing rEFInd os_arch.png icon for installed kernels...
When=PostTransaction
Exec=/usr/local/bin/archx-refind-sync-icons
EOF

				cat << 'EOF' > /mnt/usr/local/bin/archx-refind-upgrade
#!/bin/bash
/usr/bin/refind-install
if [ -f /boot/EFI/BOOT/BOOTX64.EFI ] && [ -f /boot/EFI/refind/refind_x64.efi ] && \
   ! find /boot/EFI -maxdepth 1 \( -iname 'Microsoft' -o -iname 'Apple' \) 2>/dev/null | grep -q .; then
	cp -f /boot/EFI/refind/refind_x64.efi /boot/EFI/BOOT/BOOTX64.EFI
	[ -d /boot/EFI/refind/drivers_x64 ] && cp -rf /boot/EFI/refind/drivers_x64 /boot/EFI/BOOT/
fi
EOF
				chmod 755 /mnt/usr/local/bin/archx-refind-upgrade

				cat << 'EOF' > /mnt/etc/pacman.d/hooks/96-archx-refind-upgrade.hook
[Trigger]
Operation=Upgrade
Type=Package
Target=refind

[Action]
Description=Updating rEFInd EFI binary (and fallback BOOTX64.EFI) on the ESP...
When=PostTransaction
Exec=/usr/local/bin/archx-refind-upgrade
EOF
			fi
		;;

		"limine")
			echo "Installation de Limine EFI..."
			arch-chroot /mnt pacman -S --needed --noconfirm limine efibootmgr 2>/dev/null || true
			mkdir -p /mnt/boot/EFI/limine
			cp -f /mnt/usr/share/limine/BOOTX64.EFI /mnt/boot/EFI/limine/BOOTX64.EFI 2>/dev/null || true

			cat << EOF > /mnt/boot/limine.conf
timeout: 3
interface_branding: ${branding}

/${branding} (${kname})
    protocol: linux
    path: boot():/${kfile}
EOF
			[ -n "${ucode_img}" ] && echo "    module_path: boot():/${ucode_img}" >> /mnt/boot/limine.conf
			cat << EOF >> /mnt/boot/limine.conf
    module_path: boot():/initramfs-${kname}.img
    cmdline: ${bootoptions}

/${branding} (${kname} Fallback)
    protocol: linux
    path: boot():/${kfile}
EOF
			[ -n "${ucode_img}" ] && echo "    module_path: boot():/${ucode_img}" >> /mnt/boot/limine.conf
			cat << EOF >> /mnt/boot/limine.conf
    module_path: boot():/initramfs-${kname}-fallback.img
    cmdline: ${bootoptions_fallback}
EOF
			local boot_disk boot_partnum
			boot_disk=$(get_parent_disk "${bootdev}")
			boot_partnum=$(lsblk -no PARTN "${bootdev}" 2>/dev/null | head -n 1)
			[ -z "${boot_partnum}" ] && boot_partnum="1"
			arch-chroot /mnt efibootmgr --create --disk "${boot_disk}" --part "${boot_partnum}" \
				--label "Arch Linux (Limine)" --loader '\EFI\limine\BOOTX64.EFI' --unicode 2>/dev/null || true

			if [ "${btrfs_root_subvols:-0}" = "1" ] && [ "${btrfs_has_snapshots:-0}" = "1" ]; then
				printf '\n//Snapshots\n' >> /mnt/boot/limine.conf
				arch-chroot /mnt pacman -S --needed --noconfirm limine-snapper-sync inotify-tools 2>/dev/null || true
				arch-chroot /mnt systemctl enable limine-snapper-sync.service 2>/dev/null || true
			fi
		;;

		*)
			echo "Installation de GRUB EFI (+ os-prober Dual-Boot)..."
			local grub_pkgs="grub efibootmgr os-prober"
			if [ "${btrfs_root_subvols:-0}" = "1" ] && [ "${btrfs_has_snapshots:-0}" = "1" ]; then
				grub_pkgs+=" grub-btrfs inotify-tools"
			fi
			arch-chroot /mnt pacman -S --needed --noconfirm ${grub_pkgs} 2>/dev/null || true

			local grub_def="/mnt/etc/default/grub"
			if [ -f "${grub_def}" ]; then
				for kp in ${extra_kparams}; do
					if ! grep "^GRUB_CMDLINE_LINUX_DEFAULT=" "${grub_def}" | grep -q "${kp}"; then
						sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=\"\(.*\)\"/GRUB_CMDLINE_LINUX_DEFAULT=\"\1 ${kp}\"/" "${grub_def}"
						sed -i 's/  */ /g' "${grub_def}"
					fi
				done
				if [ "${luksroot:-0}" = "1" ]; then
					local cid="${luksrootuuid:-${rootuuid}}"
					sed -i "/^GRUB_CMDLINE_LINUX=/c\GRUB_CMDLINE_LINUX=\"rd.luks.name=${cid}=root cryptdevice=UUID=${cid}:root\"" "${grub_def}"
				fi
				sed -i 's/^#GRUB_DISABLE_OS_PROBER=false/GRUB_DISABLE_OS_PROBER=false/' "${grub_def}"
				grep -q "^GRUB_DISABLE_OS_PROBER=false" "${grub_def}" || echo "GRUB_DISABLE_OS_PROBER=false" >> "${grub_def}"
			fi

			if [ "${btrfs_root_subvols:-0}" = "1" ] && [ "${btrfs_has_snapshots:-0}" = "1" ]; then
				arch-chroot /mnt systemctl enable grub-btrfsd.service 2>/dev/null || true
			fi
			arch-chroot /mnt grub-install --target=x86_64-efi --efi-directory=/boot --bootloader-id=GRUB --recheck
			arch-chroot /mnt mkdir -p /boot/grub
			arch-chroot /mnt grub-mkconfig -o /boot/grub/grub.cfg
		;;
	esac

	install_uefi_fallback_loader "${bl_type}"

	if [ "${set_efi_default}" = "1" ]; then
		set_uefi_boot_first "${bl_type}"
	fi
}

menu_bootloaders_uefi(){
	local options=()
	options+=("grub" "${txtgrubdesc}")
	options+=("refind" "${txtrefinddesc}")
	options+=("limine" "${txtliminedesc}")
	options+=("systemd-boot" "${txtsystemdbootdesc}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtbootloadermenu}" --cancel-button "${txtback}" --menu "" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		local chosen_kparams=""
		if dialog --backtitle "${apptitle}" --title "${txtkparamstitle}" \
			--yesno "${txtkparamsdesc}" 0 0; then
			chosen_kparams="${ARCHX_PERF_KPARAMS}"
			configure_disable_ipv6_sysctl "/mnt"
		fi
		local set_efi_default="0"
		if dialog --backtitle "${apptitle}" --title "${txtsetefidefaulttitle}" \
			--yesno "${txtsetefidefaultdesc}" 0 0; then
			set_efi_default="1"
		fi
		clea
		install_bootloader_uefi "${sel}" "${chosen_kparams}" "Arch Linux (UEFI)" "${set_efi_default}"
		pressanykey
	fi
}
