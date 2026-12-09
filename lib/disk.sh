#!/bin/bash
# ==============================================================================
# archx — 100% UEFI / GPT Disk Partitioning, Formatting & Mounting Module
# Shared by Guided Semi-Auto mode and Full-Auto Stellaris profiles
# ==============================================================================

choose_btrfs_mount_opts(){
	local options_btrfs_opts=()
	options_btrfs_opts+=("compress=zstd:1" "${txtbtrfsoptcompress}" on)
	options_btrfs_opts+=("nodatacow" "${txtbtrfsoptnodatacow}" off)
	options_btrfs_opts+=("nodatasum" "${txtbtrfsoptnodatasum}" off)
	local sel_btrfs_opts
	sel_btrfs_opts=$(dialog --backtitle "${apptitle}" --title "${txtbtrfsmountopts}" --checklist "${txtbtrfsmountoptsdesc}" 0 0 0 \
		"${options_btrfs_opts[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		btrfs_opts="rw,noatime,ssd,commit=120,space_cache=v2"
		for opt in ${sel_btrfs_opts}; do
			local clean_opt
			clean_opt=$(echo "${opt}" | sed 's/"//g')
			btrfs_opts="${btrfs_opts},${clean_opt}"
		done
		btrfs_opts_configured=1
	fi
}

diskpartmenu(){
	local nextitem="${1:-.}"
	local options=()
	options+=("${txtautoparts}" "${txtautopartsdesc}")
	options+=("${txteditparts} (cgdisk)" "GPT")
	options+=("${txteditparts} (cfdisk)" "GPT")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtdiskpartmenu}" --cancel-button "${txtback}" --default-item "${nextitem}" --menu "" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		case ${sel} in
			"${txtautoparts}")
				diskpartautoefi
				nextitem="${txtautoparts}"
			;;
			"${txteditparts} (cgdisk)")
				diskpartcgdisk
				nextitem="${txteditparts} (cgdisk)"
			;;
			"${txteditparts} (cfdisk)")
				diskpartcfdisk
				nextitem="${txteditparts} (cfdisk)"
			;;
		esac
		diskpartmenu "${nextitem}"
	fi
}

diskpartautoefi(){
	local device
	device=$(selectdisk_efi "${txtautoparts}")
	if [ "$?" = "0" ]; then
		if dialog --backtitle "${apptitle}" --title "${txtautoparts}" --defaultno --yesno "${txtautopartsconfirm//%1/${device}}" 0 0; then
			local want_swap="0"
			if dialog --backtitle "${apptitle}" --title "${txtautoparts}" --defaultno --yesno "${txtcreateswap}" 0 0; then
				want_swap="1"
			fi

			local want_home="0"
			local root_size="150G"
			if dialog --backtitle "${apptitle}" --title "${txtautoparts}" --defaultno --yesno "${txtcreatehome}" 0 0; then
				want_home="1"
				root_size=$(dialog --backtitle "${apptitle}" --title "Root (/) size" \
					--inputbox "Taille de la partition racine '/' (ex: 150G, 250G, 500G) :\nLe reste du disque sera attribué à /home." 0 0 "150G" \
					3>&1 1>&2 2>&3)
				if [ "$?" != "0" ] || [ -z "${root_size}" ]; then
					root_size="150G"
				fi
			fi

			clear
			echo "${txtautopartclear}"
			parted -s "${device}" mklabel gpt
			echo "${txtautopartcreate//%1/EFI System Partition (2GB)}"
			sgdisk "${device}" -n=1:0:+2048M -t=1:ef00 -c=1:EFI
			bootdev=$(get_partition_name "${device}" 1)

			local next_p=2
			swapdev=""
			if [ "${want_swap}" = "1" ]; then
				echo "${txtautopartcreate//%1/swap}"
				local swapsize
				swapsize=$(awk '/MemTotal/ {print int($2/1000)"M"}' /proc/meminfo)
				sgdisk "${device}" -n=${next_p}:0:+${swapsize} -t=${next_p}:8200 -c=${next_p}:swap
				swapdev=$(get_partition_name "${device}" "${next_p}")
				next_p=$((next_p + 1))
			fi

			homedev=""
			if [ "${want_home}" = "1" ]; then
				echo "${txtautopartcreate//%1/root (${root_size})}"
				sgdisk "${device}" -n=${next_p}:0:+${root_size} -t=${next_p}:8300 -c=${next_p}:root
				rootdev=$(get_partition_name "${device}" "${next_p}")
				next_p=$((next_p + 1))
				echo "${txtautopartcreate//%1/home}"
				sgdisk "${device}" -n=${next_p}:0:0 -t=${next_p}:8302 -c=${next_p}:home
				homedev=$(get_partition_name "${device}" "${next_p}")
			else
				echo "${txtautopartcreate//%1/root}"
				sgdisk "${device}" -n=${next_p}:0:0 -t=${next_p}:8300 -c=${next_p}:root
				rootdev=$(get_partition_name "${device}" "${next_p}")
			fi

			partprobe "${device}" 2>/dev/null || true
			sleep 1
			lsblk -o NAME,SIZE,PARTLABEL,FSTYPE "${device}"
			pressanykey
		fi
	fi
}

diskpartcgdisk(){
	local device
	device=$(selectdisk_efi "${txteditparts} (cgdisk)")
	if [ "$?" = "0" ]; then
		clear
		cgdisk "${device}"
	fi
}

diskpartcfdisk(){
	local device
	device=$(selectdisk_efi "${txteditparts} (cfdisk)")
	if [ "$?" = "0" ]; then
		clear
		cfdisk "${device}"
	fi
}

selectparts(){
	local on_mount_callback="${1:-}"
	local live_disk
	live_disk=$(get_live_usb_disk)
	local items
	items=$(lsblk -p -n -l -o NAME,TYPE,SIZE,FSTYPE,PARTLABEL -e 7,11 2>/dev/null)
	local options=()
	local IFS_ORIG="${IFS}"
	IFS=$'\n'
	for line in ${items}; do
		local p_name p_type p_info
		p_name=$(echo "${line}" | awk '{print $1}')
		p_type=$(echo "${line}" | awk '{print $2}')
		if [ "${p_type}" != "part" ] && [ "${p_type}" != "crypt" ]; then
			continue
		fi
		if [ -n "${live_disk}" ] && [[ "${p_name}" == "${live_disk}"* ]]; then
			continue
		fi
		p_info=$(echo "${line}" | awk '{$1=""; $2=""; sub(/^ +/, ""); print}')
		options+=("${p_name}" "${p_info}")
	done
	IFS="${IFS_ORIG}"

	if [ "${#options[@]}" -eq 0 ]; then
		dialog --backtitle "${apptitle}" --title "${txtselectpartsmenu}" \
			--msgbox "${txtnopartsavail}" 0 0
		return 1
	fi

	bootdev=$(dialog --backtitle "${apptitle}" --title "${txtselectpartsmenu}" --default-item "${bootdev}" --menu "${txtselectdevice//%1/boot EFI (/boot)}" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" != "0" ] || [ -z "${bootdev}" ]; then
		return 1
	fi

	swapdev=$(dialog --backtitle "${apptitle}" --title "${txtselectpartsmenu}" --default-item "${swapdev:-none}" --menu "${txtselectdevice//%1/swap (${txtoptional} - ZRAM)}" 0 0 0 \
		"none" "${txtswapnone}" \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" != "0" ]; then
		return 1
	fi
	[ "${swapdev}" = "none" ] && swapdev=""

	rootdev=$(dialog --backtitle "${apptitle}" --title "${txtselectpartsmenu}" --default-item "${rootdev}" --menu "${txtselectdevice//%1/root (/)}" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" != "0" ] || [ -z "${rootdev}" ]; then
		return 1
	fi
	realrootdev="${rootdev}"

	homedev=$(dialog --backtitle "${apptitle}" --title "${txtselectpartsmenu}" --default-item "${homedev:-none}" --menu "${txtselectdevice//%1/home (/home - ${txtoptional})}" 0 0 0 \
		"none" "${txthomeincluded}" \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" != "0" ]; then
		return 1
	fi
	[ "${homedev}" = "none" ] && homedev=""

	local msg="${txtselecteddevices}\n\n"
	msg+="EFI boot : ${bootdev}\n"
	msg+="swap     : ${swapdev:-aucun (ZRAM)}\n"
	msg+="root     : ${rootdev}\n"
	msg+="home     : ${homedev:-inclus dans /}\n\n"
	if dialog --backtitle "${apptitle}" --title "${txtselectpartsmenu}" --yesno "${msg}" 0 0; then
		isnvme=0
		[[ "${bootdev}" == /dev/nvme* ]] && isnvme=1
		[[ "${rootdev}" == /dev/nvme* ]] && isnvme=1
		mountmenu "${on_mount_callback}"
	fi
}

mountmenu(){
	local on_mount_callback="${1:-}"
	local nextitem="${2:-.}"
	local options=()
	options+=("${txtformatdevices}" "${txtformatdevicesdesc}")
	options+=("${txtmount}" "${txtmountdesc}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtformatmountmenu}" --cancel-button "${txtback}" --default-item "${nextitem}" --menu "" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		case ${sel} in
			"${txtformatdevices}")
				formatdevices
				nextitem="${txtmount}"
			;;
			"${txtmount}")
				if mountparts; then
					if [ -n "${on_mount_callback}" ]; then
						"${on_mount_callback}"
						return 0
					fi
				fi
				nextitem="${txtmount}"
			;;
		esac
		mountmenu "${on_mount_callback}" "${nextitem}"
	fi
}

formatdevices(){
	if dialog --backtitle "${apptitle}" --title "${txtformatdevices}" --defaultno --yesno "${txtformatdeviceconfirm}" 0 0; then
		fspkgs=""
		if [ -n "${bootdev}" ]; then
			formatbootdevice boot "${bootdev}" || return 1
		fi
		if [ -n "${swapdev}" ]; then
			formatswapdevice swap "${swapdev}" || return 1
		fi
		formatdevice root "${rootdev}" || return 1
		if [ -n "${homedev}" ]; then
			formatdevice home "${homedev}" || return 1
		fi
	fi
}

formatbootdevice(){
	local options=()
	options+=("fat32" "Formater en FAT32 (Nouvelle partition EFI)")
	options+=("keep" "Ne PAS formater (Réutiliser ESP existante / Dual-Boot)")
	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtformatbootdevice}" --menu "${txtselectpartformatboot//%1/${1} (${2})}" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" != "0" ]; then
		return 1
	fi
	clear
	fspkgs="${fspkgs} dosfstools"
	if [ "${sel}" = "fat32" ]; then
		echo "${txtformatingpart//%1/${2}} FAT32 (EFI)"
		echo "----------------------------------------------"
		mkfs.fat -F32 "${2}"
	else
		echo "Conservation de la partition EFI existante ${2} (Dual-Boot)..."
	fi
	pressanykey
}

formatswapdevice(){
	clear
	echo "${txtformatingpart//%1/${swapdev}} swap"
	echo "----------------------------------------------"
	mkswap "${swapdev}"
	pressanykey
}

formatdevice(){
	local options=()
	if [ "${1}" = "home" ]; then
		options+=("keep" "Ne PAS formater (Conserver les données /home existantes)")
	fi
	options+=("btrfs" "(Moderne - Sous-volumes, compression ou Lab nodatacow)")
	options+=("ext4" "(Classique stable)")
	options+=("xfs" "(Haute performance)")
	options+=("f2fs" "(Optimisé Flash/SSD)")
	if [ "${3}" != "noluks" ]; then
		options+=("luks" "Chiffrement LUKS")
	fi

	local title="${txtformatdevice}"
	local prompt="${txtselectpartformat//%1/${1} (${2})}"
	if [ "${1}" = "root" ]; then
		title="${txtformatrootdevice}"
		prompt="${txtselectpartformatroot//%1/${1} (${2})}"
	fi

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${title}" --menu "${prompt}" 0 0 0 \
		"${options[@]}" \
		3>&1 1>&2 2>&3)
	if [ "$?" != "0" ]; then
		return 1
	fi
	clear
	if [ "${sel}" = "keep" ]; then
		echo "Conservation de la partition ${1} (${2}) sans formatage..."
		pressanykey
		return 0
	fi

	echo "${txtformatingpart//%1/${2}} ${sel}"
	echo "----------------------------------------------"
	case ${sel} in
		btrfs)
			fspkgs="${fspkgs} btrfs-progs"
			mkfs.btrfs -f "${2}"
			choose_btrfs_mount_opts
			if [ "${1}" = "root" ]; then
				local options_btrfs=()
				local btrfs_prompt="${txtbtrfsconfirm//%1/${2}}"
				if [[ "${btrfs_opts}" == *"nodatacow"* ]] || [[ "${btrfs_opts}" == *"nodatasum"* ]]; then
					# Lab mode (nodatacow/nodatasum): do not offer snapshots layout
					options_btrfs+=("subvolumes_nosnap" "${txtbtrfssubvolsnosnap}")
					options_btrfs+=("simple" "${txtbtrfssimple}")
					btrfs_prompt="${txtbtrfsconfirmnosnap//%1/${2}}"
				else
					options_btrfs+=("subvolumes" "${txtbtrfssubvols}")
					options_btrfs+=("subvolumes_nosnap" "${txtbtrfssubvolsnosnap}")
					options_btrfs+=("simple" "${txtbtrfssimple}")
				fi
				local btrfs_choice
				btrfs_choice=$(dialog --backtitle "${apptitle}" --title "${txtbtrfslayout}" --menu "${btrfs_prompt}" 0 0 0 \
					"${options_btrfs[@]}" \
					3>&1 1>&2 2>&3)
				if [ "${btrfs_choice}" = "subvolumes" ]; then
					echo "Création des sous-volumes Btrfs (@, @home, @snapshots, @var_log, @pkg)..."
					mount "${2}" /mnt
					btrfs subvolume create /mnt/@
					btrfs subvolume create /mnt/@home
					btrfs subvolume create /mnt/@snapshots
					btrfs subvolume create /mnt/@var_log
					btrfs subvolume create /mnt/@pkg
					umount /mnt
					btrfs_root_subvols=1
					btrfs_has_snapshots=1
				elif [ "${btrfs_choice}" = "subvolumes_nosnap" ]; then
					echo "Création des sous-volumes Btrfs sans snapshots (@, @home, @var_log, @pkg)..."
					mount "${2}" /mnt
					btrfs subvolume create /mnt/@
					btrfs subvolume create /mnt/@home
					btrfs subvolume create /mnt/@var_log
					btrfs subvolume create /mnt/@pkg
					umount /mnt
					btrfs_root_subvols=1
					btrfs_has_snapshots=0
				else
					mount "${2}" /mnt
					btrfs subvolume create /mnt/root
					btrfs subvolume set-default /mnt/root
					umount /mnt
					btrfs_root_subvols=0
					btrfs_has_snapshots=0
				fi
			fi
		;;
		ext4)
			mkfs.ext4 -F "${2}"
		;;
		xfs)
			fspkgs="${fspkgs} xfsprogs"
			mkfs.xfs -f "${2}"
		;;
		f2fs)
			fspkgs="${fspkgs} f2fs-tools"
			mkfs.f2fs -f "${2}"
		;;
		luks)
			echo "${txtcreateluksdevice}"
			cryptsetup luksFormat "${2}" || { pressanykey; return 1; }
			echo "${txtopenluksdevice}"
			cryptsetup luksOpen "${2}" "${1}" || { pressanykey; return 1; }
			formatdevice "${1}" "/dev/mapper/${1}" noluks
			if [ "${1}" = "root" ]; then
				realrootdev="${rootdev}"
				rootdev="/dev/mapper/${1}"
				luksroot=1
				luksrootuuid=$(cryptsetup luksUUID "${2}")
			else
				case ${1} in
					home) homedev="/dev/mapper/${1}" ;;
				esac
				luksdrive=1
				crypttab+="\n${1}    UUID=$(cryptsetup luksUUID "${2}")    none"
			fi
		;;
	esac
	pressanykey
}

mountparts(){
	clear
	if [ -n "${rootdev}" ] && [ "$(blkid -s TYPE -o value "${rootdev}" 2>/dev/null)" = "btrfs" ]; then
		if [ "${btrfs_opts_configured}" != "1" ]; then
			choose_btrfs_mount_opts
		fi
		if [ "${btrfs_root_subvols}" != "1" ]; then
			mount "${rootdev}" /mnt 2>/dev/null
			if [ -d "/mnt/@" ]; then
				btrfs_root_subvols=1
				if [ -d "/mnt/@snapshots" ]; then
					btrfs_has_snapshots=1
				else
					btrfs_has_snapshots=0
				fi
			fi
			umount /mnt 2>/dev/null
		fi
		if [ "${btrfs_root_subvols}" = "1" ]; then
			echo "Montage des sous-volumes Btrfs (${btrfs_opts})..."
			mount -o "${btrfs_opts},subvol=@" "${rootdev}" /mnt || return 1
			mkdir -p /mnt/home /mnt/var/log /mnt/var/cache/pacman/pkg
			if [ -z "${homedev}" ]; then
				mount -o "${btrfs_opts},subvol=@home" "${rootdev}" /mnt/home
			fi
			if [ "${btrfs_has_snapshots}" = "1" ]; then
				mkdir -p /mnt/.snapshots
				mount -o "${btrfs_opts},subvol=@snapshots" "${rootdev}" /mnt/.snapshots
			fi
			mount -o "${btrfs_opts},subvol=@var_log" "${rootdev}" /mnt/var/log
			mount -o "${btrfs_opts},subvol=@pkg" "${rootdev}" /mnt/var/cache/pacman/pkg
		else
			mount -o "${btrfs_opts}" "${rootdev}" /mnt || return 1
		fi
	else
		mount "${rootdev}" /mnt || return 1
	fi

	if [ -n "${bootdev}" ]; then
		mkdir -p /mnt/boot
		mount "${bootdev}" /mnt/boot || return 1
	fi
	if [ -n "${homedev}" ]; then
		mkdir -p /mnt/home
		mount "${homedev}" /mnt/home || return 1
	fi
	if [ -n "${swapdev}" ]; then
		swapon "${swapdev}" 2>/dev/null || true
	fi
	return 0
}

unmountdevices(){
	clear
	rm -rf /mnt/root/archx /mnt/root/lib /mnt/etc/sudoers.d/99-archx-temp 2>/dev/null || true
	echo "Démontage de /mnt..."
	umount -R /mnt 2>/dev/null || true
	if [ -n "${swapdev}" ]; then
		swapoff "${swapdev}" 2>/dev/null || true
	fi
	pressanykey
}
