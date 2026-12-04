#!/bin/bash
# ==============================================================================
# archx — Guided Semi-Auto Base Installation & System Configuration Module
# Supports both Minimal CLI/Server installs and full Workstation transition
# ==============================================================================

menu_guided_install(){
	local nextitem="${1:-.}"
	local options=()
	options+=("${txtdiskpartmenu}" "GPT / UEFI uniquement")
	options+=("${txtselectpartsmenu}" "Formater, monter & installer")
	options+=("${txtunmount}" "")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtmodeguided}" --cancel-button "${txtback}" --default-item "${nextitem}" --menu "" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		case ${sel} in
			"${txtdiskpartmenu}")
				diskpartmenu
				nextitem="${txtselectpartsmenu}"
			;;
			"${txtselectpartsmenu}")
				selectparts "menu_base_install"
				nextitem="${txtunmount}"
			;;
			"${txtunmount}")
				unmountdevices
				nextitem="${txtdiskpartmenu}"
			;;
		esac
		menu_guided_install "${nextitem}"
	fi
}

menu_base_install(){
	local nextitem="${1:-.}"
	local options=()
	options+=("${txtfiltermirrorlist}" "Germany, France — 15 miroirs HTTPS (${txtoptional})")
	options+=("${txteditmirrorlist}" "(${txtoptional})")
	options+=("${txtcachyosrepo}" "(${txtoptional})")
	options+=("${txtinstallarchlinux}" "pacstrap")
	options+=("${txtconfigarchlinux}" "Hostname, Locale, User, fstab, Bootloader, Post-install")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtinstallmenu}" --cancel-button "${txtunmount}" --default-item "${nextitem}" --menu "" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		case ${sel} in
			"${txtfiltermirrorlist}")
				clear
				echo "Optimisation des miroirs avec Reflector (Germany, France - 15 miroirs HTTPS)..."
				pacman -S --needed --noconfirm reflector 2>/dev/null || true
				reflector --country Germany,France --latest 15 --protocol https --sort rate --save /etc/pacman.d/mirrorlist || true
				pressanykey
				nextitem="${txtinstallarchlinux}"
			;;
			"${txteditmirrorlist}")
				${EDITOR:-nano} /etc/pacman.d/mirrorlist
				nextitem="${txtinstallarchlinux}"
			;;
			"${txtcachyosrepo}")
				clear
				enable_cachyos_repos 0
				pressanykey
				nextitem="${txtinstallarchlinux}"
			;;
			"${txtinstallarchlinux}")
				run_guided_pacstrap && nextitem="${txtconfigarchlinux}"
			;;
			"${txtconfigarchlinux}")
				menu_config_mnt
				nextitem="${txtconfigarchlinux}"
			;;
		esac
		menu_base_install "${nextitem}"
	else
		unmountdevices
	fi
}

run_guided_pacstrap(){
	local pkgs="base base-devel networkmanager iwd wireless-regdb sudo git wget curl nano bash-completion"
	local k_opts=()
	k_opts+=("linux-cachyos" "CachyOS Performance (Recommandé)")
	k_opts+=("linux" "Arch Linux Standard")
	k_opts+=("linux-lts" "Arch Linux LTS")
	k_opts+=("linux-zen" "Arch Linux Zen")
	k_opts+=("linux-hardened" "Arch Linux Hardened")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtinstallarchlinuxkernel}" --menu "" 0 0 0 \
		"${k_opts[@]}" 3>&1 1>&2 2>&3)
	[ "$?" != "0" ] && return 1

	chosen_kernel="${sel}"
	pkgs+=" ${chosen_kernel}"
	if [ "${chosen_kernel}" = "linux-cachyos" ]; then
		clear
		enable_cachyos_repos 0
		pkgs+=" cachyos-keyring cachyos-mirrorlist"
		[ "${cachy_arch}" = "v4" ] && pkgs+=" cachyos-v4-mirrorlist"
		[ "${cachy_arch}" = "v3" ] && pkgs+=" cachyos-v3-mirrorlist"
	fi

	local cpu_vendor intel_state="off" amd_state="off" zram_state="off"
	cpu_vendor=$(grep -m1 "vendor_id" /proc/cpuinfo 2>/dev/null | awk '{print $3}')
	[ "${cpu_vendor}" = "GenuineIntel" ] && intel_state="on"
	[ "${cpu_vendor}" = "AuthenticAMD" ] && amd_state="on"
	[ -z "${swapdev}" ] && zram_state="on"

	local fw_opts=()
	fw_opts+=("${chosen_kernel}-headers" "Kernel Headers (${chosen_kernel})" on)
	fw_opts+=("dkms" "Dynamic Kernel Module Support (DKMS)" on)
	fw_opts+=("linux-firmware" "Firmwares matériels" on)
	fw_opts+=("intel-ucode" "Microcode CPU Intel" "${intel_state}")
	fw_opts+=("amd-ucode" "Microcode CPU AMD" "${amd_state}")
	fw_opts+=("zram-generator" "ZRAM Swap en RAM (lz4, swappiness=180)" "${zram_state}")
	fw_opts+=("sof-firmware" "Sound Open Firmware" off)
	if [ "${chosen_kernel}" = "linux-cachyos" ] || grep -q "\[cachyos\]" /etc/pacman.conf; then
		fw_opts+=("cachyos-settings" "CachyOS Settings & Tweaks" on)
	fi

	sel=$(dialog --backtitle "${apptitle}" --title "${txtinstallarchlinuxfirmwares}" --checklist "" 0 0 0 \
		"${fw_opts[@]}" 3>&1 1>&2 2>&3)
	[ "$?" != "0" ] && return 1
	for itm in ${sel}; do
		pkgs+=" $(echo "${itm}" | sed 's/"//g')"
	done

	local fs_opts=()
	fs_opts+=("dosfstools" "EFI FAT32 (Requis)" on)
	if [[ "${fspkgs}" == *"btrfs-progs"* ]] || [ "${btrfs_root_subvols:-0}" = "1" ]; then
		fs_opts+=("btrfs-progs" "Btrfs" on)
	else
		fs_opts+=("btrfs-progs" "Btrfs" off)
	fi
	[[ "${fspkgs}" == *"xfsprogs"* ]] && fs_opts+=("xfsprogs" "XFS" on) || fs_opts+=("xfsprogs" "XFS" off)
	[[ "${fspkgs}" == *"f2fs-tools"* ]] && fs_opts+=("f2fs-tools" "F2FS" on) || fs_opts+=("f2fs-tools" "F2FS" off)
	fs_opts+=("lvm2" "LVM2" off)

	sel=$(dialog --backtitle "${apptitle}" --title "${txtinstallarchlinuxfilesystems}" --checklist "" 0 0 0 \
		"${fs_opts[@]}" 3>&1 1>&2 2>&3)
	[ "$?" != "0" ] && return 1
	for itm in ${sel}; do
		pkgs+=" $(echo "${itm}" | sed 's/"//g')"
	done

	clear
	echo "pacstrap /mnt ${pkgs}"
	pacstrap /mnt ${pkgs}
	local rc=$?
	if [ "${rc}" -ne 0 ]; then
		echo "ERREUR CRITIQUE : pacstrap a échoué (code ${rc})."
		pressanykey
		return 1
	fi

	propagate_cachyos_repos_to_mnt
	optimize_makepkg "/mnt"
	if grep -q "\[cachyos" /mnt/etc/pacman.conf 2>/dev/null; then
		install_cachy_update_and_replacements "/mnt" ""
	fi
	if [[ "${pkgs}" == *"zram-generator"* ]]; then
		configure_zram "/mnt"
	fi
	arch-chroot /mnt systemctl enable NetworkManager.service 2>/dev/null || true

	if [ "${lang}" = "fr" ]; then
		apply_keyboard_and_locale "/mnt" "fr" "fr_FR.UTF-8"
		configure_wifi_fr_iwd "/mnt"
	else
		apply_keyboard_and_locale "/mnt" "us" "en_US.UTF-8"
	fi
	configure_dnsmasq_cache "/mnt"

	pressanykey
	return 0
}

menu_config_mnt(){
	local nextitem="${1:-.}"
	local options=()
	options+=("${txtsethostname}" "")
	options+=("${txtsetlocale}" "")
	options+=("${txtsettime}" "")
	options+=("${txtsetrootpassword}" "")
	options+=("${txtsetuser}" "")
	options+=("${txtgeneratefstab}" "")
	options+=("${txtcachyostweaks}" "")
	options+=("${txtbootloader}" "")
	options+=("${txtextrasmenu}" "")
	options+=("${txtpostinstallmenu}" "${txtpostinstalldesc}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtarchconfigmenu}" --cancel-button "${txtback}" --default-item "${nextitem}" --menu "" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		case ${sel} in
			"${txtsethostname}")
				local hn
				hn=$(dialog --backtitle "${apptitle}" --title "${txtsethostname}" --inputbox "" 0 0 "archlinux" 3>&1 1>&2 2>&3)
				if [ "$?" = "0" ] && [ -n "${hn}" ]; then
					echo "${hn}" > /mnt/etc/hostname
					cat << EOF > /mnt/etc/hosts
127.0.0.1   localhost
::1         localhost
127.0.1.1   ${hn}.localdomain ${hn}
EOF
				fi
				nextitem="${txtsetlocale}"
			;;
			"${txtsetlocale}")
				local l_sel
				l_sel=$(dialog --backtitle "${apptitle}" --title "${txtsetlocale}" --menu "" 0 0 0 \
					"fr" "Français (fr_FR.UTF-8 + AZERTY fr + Wi-Fi FR/iwd)" \
					"en" "English (en_US.UTF-8 + QWERTY us)" \
					3>&1 1>&2 2>&3)
				if [ "$?" = "0" ]; then
					clear
					if [ "${l_sel}" = "fr" ]; then
						apply_keyboard_and_locale "/mnt" "fr" "fr_FR.UTF-8"
						configure_wifi_fr_iwd "/mnt"
					else
						apply_keyboard_and_locale "/mnt" "us" "en_US.UTF-8"
					fi
					pressanykey
				fi
				nextitem="${txtsettime}"
			;;
			"${txtsettime}")
				local tz
				tz=$(dialog --backtitle "${apptitle}" --title "${txtsettime}" --inputbox "Fuseau horaire (ex: Europe/Paris, UTC) :" 0 0 "Europe/Paris" 3>&1 1>&2 2>&3)
				if [ "$?" = "0" ] && [ -f "/mnt/usr/share/zoneinfo/${tz}" ]; then
					clear
					ln -sf "/usr/share/zoneinfo/${tz}" /mnt/etc/localtime
					arch-chroot /mnt hwclock --systohc --utc
					arch-chroot /mnt systemctl enable systemd-timesyncd.service 2>/dev/null || true
					pressanykey
				fi
				nextitem="${txtsetrootpassword}"
			;;
			"${txtsetrootpassword}")
				clear
				arch-chroot /mnt passwd
				pressanykey
				nextitem="${txtsetuser}"
			;;
			"${txtsetuser}")
				create_user_in_mnt
				nextitem="${txtgeneratefstab}"
			;;
			"${txtgeneratefstab}")
				clear
				echo "Génération de /mnt/etc/fstab (UUID)..."
				genfstab -U -p /mnt > /mnt/etc/fstab
				if [ "${luksdrive:-0}" = "1" ] && [ -n "${crypttab}" ]; then
					echo -e "${crypttab}" >> /mnt/etc/crypttab
				fi
				cat /mnt/etc/fstab
				pressanykey
				nextitem="${txtcachyostweaks}"
			;;
			"${txtcachyostweaks}")
				clear
				apply_adios_ioscheduler "/mnt"
				apply_sysctl_tweaks "/mnt"
				configure_journald_limit "/mnt"
				optimize_mkinitcpio_plymouth "/mnt" 0
				pressanykey
				nextitem="${txtbootloader}"
			;;
			"${txtbootloader}")
				menu_bootloaders_uefi
				nextitem="${txtextrasmenu}"
			;;
			"${txtextrasmenu}")
				menu_cli_extras_mnt
				nextitem="${txtpostinstallmenu}"
			;;
			"${txtpostinstallmenu}")
				launch_postinstall_in_chroot
				nextitem="${txtpostinstallmenu}"
			;;
		esac
		menu_config_mnt "${nextitem}"
	fi
}

create_user_in_mnt(){
	local uname
	uname=$(dialog --backtitle "${apptitle}" --title "${txtsetuser}" --inputbox "${txtusernameprompt}" 0 0 "" 3>&1 1>&2 2>&3)
	[ "$?" != "0" ] || [ -z "${uname}" ] && return 1
	clear
	arch-chroot /mnt useradd -m -G wheel,lp,sys,network,power,video,audio,storage,input -s /bin/bash "${uname}"
	arch-chroot /mnt passwd "${uname}"
	mkdir -p /mnt/etc/sudoers.d
	sed -i 's/^# %wheel ALL=(ALL:ALL) ALL/%wheel ALL=(ALL:ALL) ALL/' /mnt/etc/sudoers
	if dialog --backtitle "${apptitle}" --title "${txtsetuser}" --yesno "${txtusersudoersnopasswd//%1/${uname}}" 0 0; then
		echo "${uname} ALL=(ALL:ALL) NOPASSWD: ALL" > "/mnt/etc/sudoers.d/${uname}"
		chmod 440 "/mnt/etc/sudoers.d/${uname}"
	fi
	dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txtusersuccess//%1/${uname}}" 0 0
}

menu_cli_extras_mnt(){
	local opts=()
	opts+=("fastfetch" "System Info CLI (autostart .bashrc)" on)
	opts+=("htop" "Process Viewer" on)
	opts+=("btop" "Modern Resource Monitor" on)
	opts+=("vim" "Vim Editor" off)
	opts+=("openssh" "SSH Client & Server" off)
	opts+=("pacman-contrib" "paccache.timer weekly cleanup" on)

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtextrasmenu}" --checklist "" 0 0 0 \
		"${opts[@]}" 3>&1 1>&2 2>&3)
	[ "$?" != "0" ] && return 1

	local pkgs=""
	for itm in ${sel}; do
		pkgs+=" $(echo "${itm}" | sed 's/"//g')"
	done
	clear
	pacstrap /mnt ${pkgs}
	if [[ "${pkgs}" == *"fastfetch"* ]]; then
		configure_fastfetch_bashrc "/mnt"
	fi
	if [[ "${pkgs}" == *"pacman-contrib"* ]]; then
		arch-chroot /mnt systemctl enable paccache.timer 2>/dev/null || true
	fi
	if [[ "${pkgs}" == *"openssh"* ]]; then
		arch-chroot /mnt systemctl enable sshd.service 2>/dev/null || true
	fi
	pressanykey
}

launch_postinstall_in_chroot(){
	clear
	echo "Préparation de l'environnement de post-installation archx dans /mnt..."
	arch-chroot /mnt pacman -S --needed --noconfirm dialog 2>/dev/null || true
	install_archx_to_target "/mnt"
	mkdir -p /mnt/root/lib
	cp -f "${scriptdir}/archx" /mnt/root/archx
	cp -rf "${libdir}/"* /mnt/root/lib/
	if [ -n "${assetsdir}" ] && [ -d "${assetsdir}" ]; then
		mkdir -p /mnt/root/assets
		cp -rf "${assetsdir}/"* /mnt/root/assets/
	fi
	chmod 755 /mnt/root/archx

	arch-chroot /mnt /root/archx --post --lang "${lang}"

	rm -rf /mnt/root/archx /mnt/root/lib /mnt/root/assets /mnt/etc/sudoers.d/99-archx-temp 2>/dev/null || true
}
