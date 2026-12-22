#!/bin/bash
# ==============================================================================
# archx — Shared Core Library (100% UEFI / GPT)
# Single source of truth for Guided, Post-Install & Full-Auto modes
# ==============================================================================

pressanykey(){
	echo ""
	read -n1 -r -p "${txtpressanykey:-Appuyez sur une touche pour continuer...}"
	echo ""
}

check_uefi_mode(){
	if [ ! -d /sys/firmware/efi/efivars ]; then
		clear
		echo "=============================================================================="
		echo " ERREUR CRITIQUE : MODE UEFI REQUIS (BIOS LEGACY NON SUPPORTÉ)"
		echo "=============================================================================="
		echo " archx est strictement 100% UEFI / GPT."
		echo " Aucune variable EFI détectée dans /sys/firmware/efi/efivars."
		echo ""
		echo " Veuillez redémarrer votre ordinateur, désactiver CSM/Legacy BIOS"
		echo " dans votre firmware UEFI et démarrer la clé USB en mode UEFI."
		echo "=============================================================================="
		exit 1
	fi
}

connect_wifi_interactive(){
	local dev
	dev=$(iwctl device list 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | awk '/station/ {print $1; exit}')
	if [ -z "${dev}" ]; then
		dev=$(ls /sys/class/net 2>/dev/null | grep -E '^wl' | head -n 1)
	fi

	if [ -n "${dev}" ] && command -v dialog >/dev/null 2>&1 && command -v iwctl >/dev/null 2>&1; then
		dialog --backtitle "${apptitle:-archx}" --infobox "Recherche des réseaux Wi-Fi sur ${dev}..." 5 55
		iwctl station "${dev}" scan 2>/dev/null || true
		sleep 3

		local raw_nets options=()
		raw_nets=$(iwctl station "${dev}" get-networks 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | tail -n +5 | sed 's/^ *>//; s/^ *//' | grep -v '^$' | grep -v '^---')
		local IFS_ORIG="${IFS}"
		IFS=$'\n'
		for line in ${raw_nets}; do
			local ssid
			ssid=$(echo "${line}" | sed -E 's/[[:space:]]+(psk|open|8021x|wep)[[:space:]]+.*$//; s/[[:space:]]+$//')
			[ -z "${ssid}" ] && continue
			options+=("${ssid}" "Wi-Fi (${dev})")
		done
		IFS="${IFS_ORIG}"
		options+=("__MANUAL_IWCTL__" "Ouvrir le shell interactif iwctl")

		local chosen_ssid
		chosen_ssid=$(dialog --backtitle "${apptitle:-archx}" --title "Connexion Wi-Fi (${dev})" \
			--cancel-button "Retour" --menu "Sélectionnez votre réseau Wi-Fi :" 0 0 0 \
			"${options[@]}" 3>&1 1>&2 2>&3)
		if [ "$?" = "0" ] && [ -n "${chosen_ssid}" ]; then
			if [ "${chosen_ssid}" = "__MANUAL_IWCTL__" ]; then
				clear
				echo "Exemples iwctl : station ${dev} get-networks -> station ${dev} connect \"SSID\" -> quit"
				iwctl || true
			else
				local psk
				psk=$(dialog --backtitle "${apptitle:-archx}" --title "Mot de passe Wi-Fi" \
					--insecure --passwordbox "Mot de passe pour « ${chosen_ssid} » (laissez vide si réseau ouvert) :" 0 0 \
					3>&1 1>&2 2>&3)
				if [ "$?" = "0" ]; then
					dialog --backtitle "${apptitle:-archx}" --infobox "Connexion à « ${chosen_ssid} » en cours..." 5 60
					if [ -n "${psk}" ]; then
						iwctl --passphrase "${psk}" station "${dev}" connect "${chosen_ssid}" >/dev/null 2>&1 || true
					else
						iwctl station "${dev}" connect "${chosen_ssid}" >/dev/null 2>&1 || true
					fi
					sleep 4
				fi
			fi
		fi
	else
		clear
		echo "Exemples iwctl : station wlan0 scan -> station wlan0 get-networks -> station wlan0 connect <SSID> -> quit"
		iwctl || true
		sleep 3
	fi
}

preflight_live_checks(){
	check_uefi_mode

	echo "Synchronisation de l'horloge réseau (NTP)..."
	timedatectl set-ntp true 2>/dev/null || true

	echo "Vérification de la connexion Internet..."
	while ! curl -fsI --connect-timeout 5 https://archlinux.org >/dev/null 2>&1 && ! ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; do
		if command -v dialog >/dev/null 2>&1; then
			if dialog --backtitle "${apptitle:-archx}" --title "Réseau hors ligne" \
				--yesno "Aucune connexion Internet n'a été détectée.\n\nVoulez-vous configurer le Wi-Fi maintenant ?" 0 0; then
				connect_wifi_interactive
				timedatectl set-ntp true 2>/dev/null || true
			else
				if dialog --backtitle "${apptitle:-archx}" --title "Quitter ?" \
					--yesno "Sans connexion Internet, l'installation ne peut pas télécharger de paquets.\n\nQuitter vers le shell root ?" 0 0; then
					clear
					exit 1
				fi
			fi
		else
			echo "ATTENTION : Aucune connexion Internet détectée ! Connectez-vous avec iwctl puis relancez archx."
			exit 1
		fi
	done
}

get_partition_name(){
	local dev="${1}"
	local pnum="${2}"
	if [[ "${dev}" =~ [0-9]$ ]]; then
		echo "${dev}p${pnum}"
	else
		echo "${dev}${pnum}"
	fi
}

get_parent_disk(){
	local part="${1}"
	local pkname
	pkname=$(lsblk -no pkname "${part}" 2>/dev/null | head -n 1)
	if [ -n "${pkname}" ]; then
		echo "/dev/${pkname}"
	else
		echo "${part}" | sed -E 's/p?[0-9]+$//'
	fi
}

get_live_usb_disk(){
	local live_src=""
	for mnt in /run/archiso/bootmnt /run/archiso/airootfs /run/archiso/copytoram; do
		live_src=$(findmnt -n -o SOURCE "${mnt}" 2>/dev/null | head -n 1)
		if [ -n "${live_src}" ] && [[ "${live_src}" == /dev/* ]] && [[ "${live_src}" != /dev/loop* ]]; then
			get_parent_disk "${live_src}"
			return 0
		fi
	done
	echo ""
}

selectdisk_efi(){
	local title="${1:-Sélectionner un disque}"
	local live_disk
	live_disk=$(get_live_usb_disk)
	local items
	items=$(lsblk -d -p -n -l -o NAME,SIZE,TRAN,MODEL -e 7,11 2>/dev/null)
	local options=()
	local IFS_ORIG="${IFS}"
	IFS=$'\n'
	for line in ${items}; do
		local d_name d_rest
		d_name=$(echo "${line}" | awk '{print $1}')
		if [ -n "${live_disk}" ] && [ "${d_name}" = "${live_disk}" ]; then
			continue
		fi
		d_rest=$(echo "${line}" | awk '{$1=""; sub(/^ +/, ""); print}')
		options+=("${d_name}" "${d_rest}")
	done
	IFS="${IFS_ORIG}"

	if [ "${#options[@]}" -eq 0 ]; then
		dialog --backtitle "${apptitle}" --title "${title}" \
			--msgbox "${txtnodiskavail:-No target disk available (Live USB is automatically excluded).}" 0 0
		return 1
	fi

	local result
	result=$(dialog --backtitle "${apptitle}" --title "${title}" \
		--menu "${txtselectdiskprompt:-Choose target disk (Live USB excluded for safety):}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" != "0" ] || [ -z "${result}" ]; then
		return 1
	fi
	echo "${result}"
	return 0
}

optimize_pacman(){
	local conf="${1:-/etc/pacman.conf}"
	if [ -f "${conf}" ]; then
		sed -i 's/^#Color/Color/' "${conf}"
		grep -q "^Color" "${conf}" || sed -i '/^#Misc options/a Color' "${conf}"
		grep -q "ILoveCandy" "${conf}" || sed -i '/^Color/a ILoveCandy' "${conf}"
		sed -i 's/^#VerbosePkgLists/VerbosePkgLists/' "${conf}"
		if grep -q "ParallelDownloads" "${conf}"; then
			sed -i 's/.*ParallelDownloads.*/ParallelDownloads = 10/' "${conf}"
		else
			sed -i '/^Color/a ParallelDownloads = 10' "${conf}"
		fi
		if grep -q "^#\[multilib\]" "${conf}"; then
			sed -i '/^#\[multilib\]/{s/^#//;n;s/^#//}' "${conf}"
		elif ! grep -q "^\[multilib\]" "${conf}"; then
			cat << 'EOF' >> "${conf}"

[multilib]
Include = /etc/pacman.d/mirrorlist
EOF
		fi
	fi
}

optimize_makepkg(){
	local target_root="${1:-}"
	local mkconf="${target_root}/etc/makepkg.conf"
	if [ -f "${mkconf}" ]; then
		if grep -q '^#*MAKEFLAGS=' "${mkconf}"; then
			sed -i 's|^#*MAKEFLAGS=.*|MAKEFLAGS="-j$(nproc)"|' "${mkconf}"
		else
			echo 'MAKEFLAGS="-j$(nproc)"' >> "${mkconf}"
		fi
		# Skip pointless local re-compression for AUR builds (3-5x faster yay/paru installs)
		if grep -q '^#*PKGEXT=' "${mkconf}"; then
			sed -i "s|^#*PKGEXT=.*|PKGEXT='.pkg.tar'|" "${mkconf}"
		else
			echo "PKGEXT='.pkg.tar'" >> "${mkconf}"
		fi
		# Disable automatic -debug split package generation for local AUR builds
		if grep -Eq '^OPTIONS=\([^)]*[[:space:]]debug([[:space:]]|\))' "${mkconf}"; then
			sed -i -E 's/(^OPTIONS=\([^)]*[[:space:]])debug([[:space:]]|\))/\1!debug\2/' "${mkconf}"
		fi
	fi
}

configure_fast_boot_shutdown(){
	local target_root="${1:-}"
	echo "Optimisation des temps de boot & extinction (DefaultTimeoutStopSec=10s, NetworkManager-wait-online off)..."
	mkdir -p "${target_root}/etc/systemd/system.conf.d"
	cat << 'EOF' > "${target_root}/etc/systemd/system.conf.d/10-archx-fast-shutdown.conf"
[Manager]
DefaultTimeoutStopSec=10s
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl disable NetworkManager-wait-online.service 2>/dev/null || true
	else
		systemctl disable NetworkManager-wait-online.service 2>/dev/null || true
		systemctl daemon-reexec 2>/dev/null || true
	fi
}

configure_pacman_maintenance(){
	local target_root="${1:-}"
	echo "Configuration du nettoyage automatique Pacman (paccache -rk2/-ruk0 + download-*) & commande archx-clean..."
	mkdir -p "${target_root}/etc/systemd/system/paccache.service.d" "${target_root}/usr/local/bin"

	cat << 'EOF' > "${target_root}/etc/systemd/system/paccache.service.d/10-archx-keep2.conf"
[Service]
ExecStart=
ExecStart=/bin/sh -c 'find /var/cache/pacman/pkg/ -maxdepth 1 -name "download-*" -exec rm -rf {} + 2>/dev/null || true; /usr/bin/paccache -rk2; /usr/bin/paccache -ruk0'
EOF

	cat << 'EOF' > "${target_root}/usr/local/bin/archx-clean"
#!/bin/bash
# archx-clean — Complete Arch / CachyOS / AUR / Flatpak cache & orphan cleaner
set -u

run_root(){
	if [ "$(id -u)" -eq 0 ]; then
		"$@"
	else
		sudo "$@"
	fi
}

target_user="${SUDO_USER:-}"
if [ -z "${target_user}" ] && [ "$(id -u)" -ne 0 ]; then
	target_user="$(id -un)"
elif [ -z "${target_user}" ]; then
	target_user=$(awk -F: '$3 >= 1000 && $3 < 60000 && $1 != "nobody" {print $1; exit}' /etc/passwd)
fi

run_as_user(){
	if [ -z "${target_user}" ]; then
		return 0
	elif [ "$(id -un)" = "${target_user}" ]; then
		bash -c "$1"
	else
		su - "${target_user}" -c "$1"
	fi
}

before_pkg=$(du -sh /var/cache/pacman/pkg 2>/dev/null | awk '{print $1}')
echo "=============================================================================="
echo " archx-clean — Nettoyage complet Pacman / AUR / Orphelins / Flatpak"
echo "=============================================================================="
echo " Taille actuelle /var/cache/pacman/pkg : ${before_pkg:-?}"

echo ""
echo ":: [1/5] Nettoyage des fichiers/dossiers temporaires corrompus (download-*)..."
run_root find /var/cache/pacman/pkg/ -maxdepth 1 -name "download-*" -exec rm -rf {} + 2>/dev/null || true

echo ":: [2/5] Nettoyage du cache Pacman (paccache -rk2 & -ruk0)..."
if command -v paccache >/dev/null 2>&1; then
	run_root paccache -rk2 || true
	run_root paccache -ruk0 || true
else
	run_root pacman -Sc --noconfirm || true
fi

echo ":: [3/5] Nettoyage du cache de compilation AUR (yay / paru)..."
if [ -n "${target_user}" ]; then
	if command -v yay >/dev/null 2>&1; then
		run_as_user "yay -Sc --noconfirm" 2>/dev/null || true
	fi
	if command -v paru >/dev/null 2>&1; then
		run_as_user "paru -Sc --noconfirm" 2>/dev/null || true
	fi
fi

echo ":: [4/5] Suppression des dépendances orphelines..."
orphans=$(pacman -Qdtq 2>/dev/null || true)
if [ -n "${orphans}" ]; then
	# shellcheck disable=SC2086
	run_root pacman -Rns --noconfirm ${orphans} || true
else
	echo "   Aucune dépendance orpheline."
fi

echo ":: [5/5] Nettoyage des runtimes Flatpak inutilisés..."
if command -v flatpak >/dev/null 2>&1; then
	flatpak uninstall --unused -y 2>/dev/null || run_root flatpak uninstall --unused -y 2>/dev/null || true
fi

after_pkg=$(du -sh /var/cache/pacman/pkg 2>/dev/null | awk '{print $1}')
echo ""
echo "=============================================================================="
echo " Nettoyage terminé ! /var/cache/pacman/pkg : ${before_pkg:-?} -> ${after_pkg:-?}"
echo "=============================================================================="
EOF
	chmod 755 "${target_root}/usr/local/bin/archx-clean"
}

run_archx_clean(){
	if [ ! -x /usr/local/bin/archx-clean ]; then
		configure_pacman_maintenance ""
	fi
	/usr/local/bin/archx-clean
}

# ------------------------------------------------------------------------------
# CachyOS Repositories (CPU v3/v4 auto-detection, Live ISO safe + Installed OS)
# ------------------------------------------------------------------------------
detect_cachyos_arch(){
	local arch="standard"
	if /usr/lib/ld-linux-x86-64.so.2 --help 2>/dev/null | grep -q "x86-64-v4 (supported"; then
		arch="v4"
	elif /usr/lib/ld-linux-x86-64.so.2 --help 2>/dev/null | grep -q "x86-64-v3 (supported"; then
		arch="v3"
	elif grep -q "avx512f" /proc/cpuinfo 2>/dev/null && grep -q "avx512bw" /proc/cpuinfo 2>/dev/null; then
		arch="v4"
	elif grep -q "avx2" /proc/cpuinfo 2>/dev/null && grep -q "bmi2" /proc/cpuinfo 2>/dev/null; then
		arch="v3"
	fi
	echo "${arch}"
}

enable_cachyos_repos(){
	local install_pkgs="${1:-0}" # 0 = Live ISO safe (DB only), 1 = install keyring+mirrorlist pkgs
	cachy_arch=$(detect_cachyos_arch)
	echo "=== Activation des dépôts CachyOS (architecture CPU : ${cachy_arch}) ==="

	pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com 2>/dev/null || \
	pacman-key --recv-keys F3B607488DB35A47 --keyserver hkps://keyserver.ubuntu.com 2>/dev/null || true
	pacman-key --lsign-key F3B607488DB35A47 2>/dev/null || true

	mkdir -p /etc/pacman.d
	cat << 'EOF' > /etc/pacman.d/cachyos-mirrorlist
Server = https://mirror.cachyos.org/repo/x86_64/$repo
Server = https://fastmirror.cachyos.org/repo/x86_64/$repo
Server = https://in-mirror.cachyos.org/repo/x86_64/$repo
Server = https://cdn77.cachyos.org/repo/x86_64/$repo
EOF

	case "${cachy_arch}" in
		"v4")
			sed -i 's/^#*Architecture\s*=.*/Architecture = auto x86_64 x86_64_v3 x86_64_v4/' /etc/pacman.conf
			cat << 'EOF' > /etc/pacman.d/cachyos-v4-mirrorlist
Server = https://mirror.cachyos.org/repo/x86_64_v4/$repo
Server = https://fastmirror.cachyos.org/repo/x86_64_v4/$repo
Server = https://in-mirror.cachyos.org/repo/x86_64_v4/$repo
Server = https://cdn77.cachyos.org/repo/x86_64_v4/$repo
EOF
			cat << 'EOF' > /tmp/cachyos-repos.conf
[cachyos-v4]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-v4-mirrorlist

[cachyos-core-v4]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-v4-mirrorlist

[cachyos-extra-v4]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-v4-mirrorlist

[cachyos]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-mirrorlist

EOF
		;;
		"v3")
			sed -i 's/^#*Architecture\s*=.*/Architecture = auto x86_64 x86_64_v3/' /etc/pacman.conf
			cat << 'EOF' > /etc/pacman.d/cachyos-v3-mirrorlist
Server = https://mirror.cachyos.org/repo/x86_64_v3/$repo
Server = https://fastmirror.cachyos.org/repo/x86_64_v3/$repo
Server = https://in-mirror.cachyos.org/repo/x86_64_v3/$repo
Server = https://cdn77.cachyos.org/repo/x86_64_v3/$repo
EOF
			cat << 'EOF' > /tmp/cachyos-repos.conf
[cachyos-v3]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-core-v3]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-extra-v3]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-mirrorlist

EOF
		;;
		*)
			sed -i 's/^#*Architecture\s*=.*/Architecture = auto x86_64/' /etc/pacman.conf
			cat << 'EOF' > /tmp/cachyos-repos.conf
[cachyos]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-mirrorlist

[cachyos-core]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-mirrorlist

[cachyos-extra]
SigLevel = PackageRequired
Include = /etc/pacman.d/cachyos-mirrorlist

EOF
		;;
	esac

	sed -i '/^\[cachyos/,/^\[core\]/{ /^\[core\]/!d }' /etc/pacman.conf 2>/dev/null || true
	sed -i '/^\[core\]/e cat /tmp/cachyos-repos.conf' /etc/pacman.conf
	rm -f /tmp/cachyos-repos.conf
	pacman -Sy

	if [ "${install_pkgs}" = "1" ]; then
		local ml_pkgs="cachyos-mirrorlist"
		[ "${cachy_arch}" = "v4" ] && ml_pkgs="cachyos-mirrorlist cachyos-v4-mirrorlist"
		[ "${cachy_arch}" = "v3" ] && ml_pkgs="cachyos-mirrorlist cachyos-v3-mirrorlist"
		pacman -S --needed --noconfirm cachyos-keyring ${ml_pkgs} 2>/dev/null || true
		sed -i 's|/\$arch_v3/|/x86_64_v3/|g; s|/\$arch/|/x86_64_v3/|g' /etc/pacman.d/cachyos-v3-mirrorlist 2>/dev/null || true
		sed -i 's|/\$arch_v4/|/x86_64_v4/|g; s|/\$arch/|/x86_64_v4/|g' /etc/pacman.d/cachyos-v4-mirrorlist 2>/dev/null || true
	fi
}

propagate_cachyos_repos_to_mnt(){
	optimize_pacman "/mnt/etc/pacman.conf"
	mkdir -p /mnt/etc/pacman.d
	cp -f /etc/pacman.d/mirrorlist /mnt/etc/pacman.d/mirrorlist 2>/dev/null || true

	if grep -q "\[cachyos" /etc/pacman.conf; then
		cp -f /etc/pacman.d/cachyos* /mnt/etc/pacman.d/ 2>/dev/null || true
		sed -i 's|/\$arch_v3/|/x86_64_v3/|g; s|/\$arch/|/x86_64_v3/|g' /mnt/etc/pacman.d/cachyos-v3-mirrorlist 2>/dev/null || true
		sed -i 's|/\$arch_v4/|/x86_64_v4/|g; s|/\$arch/|/x86_64_v4/|g' /mnt/etc/pacman.d/cachyos-v4-mirrorlist 2>/dev/null || true

		local host_arch_line
		host_arch_line=$(grep "^Architecture" /etc/pacman.conf | head -n 1)
		if [ -n "${host_arch_line}" ]; then
			sed -i "s/^#*Architecture\s*=.*/${host_arch_line}/" /mnt/etc/pacman.conf
		fi
		sed -i '/^\[cachyos/,/^\[core\]/{ /^\[core\]/!d }' /mnt/etc/pacman.conf 2>/dev/null || true
		sed -n '/^\[cachyos/,/^\[core\]/{ /^\[core\]/!p }' /etc/pacman.conf > /tmp/mnt-cachyos.conf
		sed -i '/^\[core\]/e cat /tmp/mnt-cachyos.conf' /mnt/etc/pacman.conf
		rm -f /tmp/mnt-cachyos.conf

		arch-chroot /mnt pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com 2>/dev/null || true
		arch-chroot /mnt pacman-key --lsign-key F3B607488DB35A47 2>/dev/null || true
		arch-chroot /mnt pacman-key --populate archlinux cachyos 2>/dev/null || true
		arch-chroot /mnt pacman -Sy
	fi
}

# ------------------------------------------------------------------------------
# System Tweaks: ADIOS, Sysctl, ZRAM, Plymouth/mkinitcpio, Wi-Fi FR/iwd, UFW
# ------------------------------------------------------------------------------
apply_adios_ioscheduler(){
	local target_root="${1:-}"
	echo "Configuration des règles udev I/O Schedulers (adios SSD/NVMe, bfq HDD)..."
	mkdir -p "${target_root}/etc/udev/rules.d"
	cat << 'EOF' > "${target_root}/etc/udev/rules.d/60-ioschedulers.rules"
# HDD
ACTION=="add|change", KERNEL=="sd[a-z]*", ATTR{queue/rotational}=="1", \
    ATTR{queue/scheduler}="bfq"

# SSD
ACTION=="add|change", KERNEL=="sd[a-z]*|mmcblk[0-9]*", ATTR{queue/rotational}=="0", \
    ATTR{queue/scheduler}="adios"

# NVMe SSD
ACTION=="add|change", KERNEL=="nvme[0-9]*", ATTR{queue/rotational}=="0", \
    ATTR{queue/scheduler}="adios"
EOF
	if [ -z "${target_root}" ]; then
		udevadm control --reload 2>/dev/null || true
		udevadm trigger 2>/dev/null || true
	fi
}

apply_sysctl_tweaks(){
	local target_root="${1:-}"
	echo "Configuration des optimisations Sysctl (split_lock, max_map_count & TCP BBR)..."
	mkdir -p "${target_root}/etc/sysctl.d"
	cat << 'EOF' > "${target_root}/etc/sysctl.d/99-splitlock.conf"
kernel.split_lock_mitigate=0
vm.max_map_count = 2147483642
EOF
	cat << 'EOF' > "${target_root}/etc/sysctl.d/99-network-bbr.conf"
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_rmem = 4096 87380 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_mtu_probing = 1
EOF
	if [ -z "${target_root}" ]; then
		sysctl -p /etc/sysctl.d/99-splitlock.conf 2>/dev/null || true
		sysctl -p /etc/sysctl.d/99-network-bbr.conf 2>/dev/null || true
	fi
}

configure_journald_limit(){
	local target_root="${1:-}"
	echo "Plafonnement du journal systemd-journald à 200M (/etc/systemd/journald.conf.d/00-archx-size.conf)..."
	mkdir -p "${target_root}/etc/systemd/journald.conf.d"
	cat << 'EOF' > "${target_root}/etc/systemd/journald.conf.d/00-archx-size.conf"
[Journal]
SystemMaxUse=200M
RuntimeMaxUse=100M
EOF
	if [ -z "${target_root}" ]; then
		systemctl restart systemd-journald.service 2>/dev/null || true
	fi
}

configure_earlyoom(){
	local target_root="${1:-}"
	echo "Installation et configuration d'earlyoom (protection anti-freeze RAM/ZRAM)..."
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm earlyoom 2>/dev/null || true
	else
		pacman -S --needed --noconfirm earlyoom 2>/dev/null || true
	fi
	mkdir -p "${target_root}/etc/default"
	cat << 'EOF' > "${target_root}/etc/default/earlyoom"
EARLYOOM_ARGS="-r 60 -m 5 -s 10 --avoid '(^|/)(systemd|sshd|gdm|plasmalogin|plasma-login-manager|cosmic-comp|gnome-shell|kwin_wayland|cinnamon|libvirtd|qemu-system-)'"
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl disable systemd-oomd.service systemd-oomd.socket 2>/dev/null || true
		arch-chroot "${target_root}" systemctl mask systemd-oomd.service systemd-oomd.socket 2>/dev/null || true
		arch-chroot "${target_root}" systemctl enable earlyoom.service 2>/dev/null || true
	else
		systemctl disable --now systemd-oomd.service systemd-oomd.socket 2>/dev/null || true
		systemctl mask systemd-oomd.service systemd-oomd.socket 2>/dev/null || true
		systemctl enable --now earlyoom.service 2>/dev/null || true
	fi
}

configure_gaming_extras(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	echo "Configuration Gaming avancée (/etc/gamemode.ini + scx_lavd auto-switch + archx-game + Steam Download Booster)..."

	# Helper script for GameMode start/end hooks (auto-switches scx_loader between scx_lavd and scx_bpfland)
	mkdir -p "${target_root}/etc" "${target_root}/usr/local/bin"
	cat << 'EOF' > "${target_root}/usr/local/bin/archx-scx-switch"
#!/bin/bash
# Non-blocking sched-ext profile switcher called by GameMode start/end hooks
command -v scxctl >/dev/null 2>&1 || exit 0
systemctl is-active --quiet scx_loader.service 2>/dev/null || exit 0
case "${1:-auto}" in
	gaming)
		scxctl switch -s scx_lavd -m gaming >/dev/null 2>&1 || scxctl switch -m gaming >/dev/null 2>&1 || true
	;;
	*)
		scxctl switch -s scx_bpfland -m auto >/dev/null 2>&1 || scxctl switch -m auto >/dev/null 2>&1 || true
	;;
esac
exit 0
EOF
	chmod 755 "${target_root}/usr/local/bin/archx-scx-switch"

	# Unified game launch wrapper for Steam / Lutris / Heroic (Wayland, NGX DLSS4, Smooth Motion, HDR, VRR FPS cap, PRIME, GameMode)
	cat << 'EOF' > "${target_root}/usr/local/bin/archx-game"
#!/bin/bash
# archx-game — Unified game launch wrapper (Steam / Lutris / Heroic)
# Examples:
#   archx-game %command%
#   archx-game --dlss4 --smooth --hdr --fps 295 %command%
#   archx-game --hud --no-ntsync --x11 %command%
use_wayland=1
use_smooth=0
use_dlss4=0
use_hdr=0
use_hud=0
use_no_ntsync=0
fps_limit=""
use_prime=1
use_gamemode=1

while [ "$#" -gt 0 ]; do
	case "${1}" in
		--smooth)      use_smooth=1; shift ;;
		--dlss4)       use_dlss4=1; shift ;;
		--hdr)         use_hdr=1; shift ;;
		--hud)         use_hud=1; shift ;;
		--no-ntsync)   use_no_ntsync=1; shift ;;
		--fps)
			if [ -n "${2:-}" ] && [[ "${2}" =~ ^[0-9]+$ ]]; then
				fps_limit="${2}"
				shift 2
			else
				echo "Erreur : --fps requiert un entier positif (ex: --fps 295)." >&2
				exit 1
			fi
		;;
		--fps=*)
			fps_val="${1#--fps=}"
			if [[ "${fps_val}" =~ ^[0-9]+$ ]]; then
				fps_limit="${fps_val}"
				shift
			else
				echo "Erreur : --fps requiert un entier positif (ex: --fps=295)." >&2
				exit 1
			fi
		;;
		--x11)         use_wayland=0; shift ;;
		--no-prime)    use_prime=0; shift ;;
		--no-gamemode) use_gamemode=0; shift ;;
		-h|--help)
			cat << 'HLP'
Usage: archx-game [options] <command...>

Default behavior (no flags):
  • Enables native Proton Wayland driver (PROTON_ENABLE_WAYLAND=1)
  • Enables NVIDIA NGX auto-updater for DLSS DLLs (PROTON_ENABLE_NGX_UPDATER=1)
  • Auto-wraps with prime-run on hybrid Optimus GPUs
  • Wraps with gamemoderun (auto-switches scx_lavd + TUXEDO TCC Custom-Perf)

Options:
  --dlss4        Force latest DLSS 4 Transformer model / Preset K via NVAPI DRS override
  --smooth       Enable NVIDIA Smooth Motion driver frame generation (NVPRESENT_ENABLE_SMOOTH_MOTION=1)
  --hdr          Enable Wayland HDR (PROTON_ENABLE_HDR=1, DXVK_HDR=1)
  --fps <N>      Cap DXVK & VKD3D frame rate to N FPS (e.g. --fps 295 for 300 Hz VRR)
  --hud          Enable MangoHud performance overlay
  --no-ntsync    Disable NTSYNC fallback for older games (PROTON_NO_NTSYNC=1)
  --x11          Disable native Proton Wayland driver (fallback to XWayland)
  --no-prime     Do not auto-wrap with prime-run on hybrid GPUs
  --no-gamemode  Do not wrap with gamemoderun
  -h, --help     Show this help

Steam launch examples:
  archx-game %command%
  archx-game --dlss4 --smooth --hdr --fps 295 %command%
  archx-game --hud --fps 144 %command%
HLP
			exit 0
		;;
		--) shift; break ;;
		*)  break ;;
	esac
done

if [ "$#" -eq 0 ]; then
	echo "Usage: archx-game [--dlss4] [--smooth] [--hdr] [--fps N] [--hud] [--no-ntsync] [--x11] <command...>" >&2
	exit 1
fi

export PROTON_ENABLE_NGX_UPDATER="${PROTON_ENABLE_NGX_UPDATER:-1}"
if [ "${use_wayland}" = "1" ]; then
	export PROTON_ENABLE_WAYLAND="${PROTON_ENABLE_WAYLAND:-1}"
fi
if [ "${use_dlss4}" = "1" ]; then
	export PROTON_DLSS_UPGRADE=1
	export DXVK_NVAPI_DRS_SETTINGS="${DXVK_NVAPI_DRS_SETTINGS:+${DXVK_NVAPI_DRS_SETTINGS},}NGX_DLSS_SR_OVERRIDE=on,NGX_DLSS_SR_OVERRIDE_RENDER_PRESET_SELECTION=render_preset_latest,NGX_DLSS_RR_OVERRIDE=on,NGX_DLSS_RR_OVERRIDE_RENDER_PRESET_SELECTION=render_preset_latest"
fi
if [ "${use_smooth}" = "1" ]; then
	export NVPRESENT_ENABLE_SMOOTH_MOTION=1
fi
if [ "${use_hdr}" = "1" ]; then
	export PROTON_ENABLE_HDR=1
	export DXVK_HDR=1
fi
if [ -n "${fps_limit}" ]; then
	export DXVK_FRAME_RATE="${fps_limit}"
	export VKD3D_FRAME_RATE="${fps_limit}"
fi
if [ "${use_no_ntsync}" = "1" ]; then
	export PROTON_NO_NTSYNC=1
fi

cmd=("$@")
if [ "${use_hud}" = "1" ] && command -v mangohud >/dev/null 2>&1; then
	cmd=(mangohud "${cmd[@]}")
fi
if [ "${use_prime}" = "1" ] && command -v prime-run >/dev/null 2>&1; then
	# Use prime-run only when multiple GPUs are present (hybrid Optimus mode)
	if [ "$(ls -1 /dev/dri/renderD* 2>/dev/null | wc -l)" -gt 1 ]; then
		cmd=(prime-run "${cmd[@]}")
	fi
fi
if [ "${use_gamemode}" = "1" ] && command -v gamemoderun >/dev/null 2>&1; then
	cmd=(gamemoderun "${cmd[@]}")
fi

exec "${cmd[@]}"
EOF
	chmod 755 "${target_root}/usr/local/bin/archx-game"

	# Unified GameMode start/end hook (DE-agnostic: sched-ext + TUXEDO TCC Custom-Perf + PPD fallback + notify-send)
	cat << 'EOF' > "${target_root}/usr/local/bin/archx-gamemode-hook"
#!/bin/bash
# Unified GameMode hook called by /etc/gamemode.ini [custom] start/end
action="${1:-end}"

# 1. Switch sched-ext profile (scx_lavd gaming <-> scx_bpfland auto)
if [ -f /usr/local/bin/archx-scx-switch ]; then
	if [ "${action}" = "start" ]; then
		/bin/bash /usr/local/bin/archx-scx-switch gaming
	else
		/bin/bash /usr/local/bin/archx-scx-switch auto
	fi
fi

# 2. Switch TUXEDO Control Center profile dynamically (or powerprofilesctl on non-TUXEDO hosts)
if systemctl is-active --quiet tccd.service 2>/dev/null && command -v gdbus >/dev/null 2>&1; then
	tcc_target_id=""
	if [ "${action}" = "start" ]; then
		if [ -f /etc/tcc/profiles ] && command -v python3 >/dev/null 2>&1; then
			tcc_target_id=$(python3 - << 'PYEOF' 2>/dev/null
import json
try:
    with open("/etc/tcc/profiles", "r", encoding="utf-8") as f:
        profiles = json.load(f)
    for p in profiles:
        if isinstance(p, dict) and p.get("name", "").lower() in ("custom-perf", "custom_perf"):
            print(p.get("id", ""))
            break
except Exception:
    pass
PYEOF
)
		fi
		# Fallback to live D-Bus query if /etc/tcc/profiles was not matched
		if [ -z "${tcc_target_id}" ] && command -v python3 >/dev/null 2>&1; then
			tcc_target_id=$(gdbus call --system --dest com.tuxedocomputers.tccd \
				--object-path /com/tuxedocomputers/tccd \
				--method com.tuxedocomputers.tccd.GetProfilesJSON 2>/dev/null | python3 -c '
import sys, ast, json
try:
    raw = sys.stdin.read().strip()
    s = ast.literal_eval(raw)[0]
    for p in json.loads(s):
        if p.get("name", "").lower() in ("custom-perf", "custom_perf"):
            print(p.get("id", ""))
            break
except Exception:
    pass
' 2>/dev/null)
		fi
		if [ -n "${tcc_target_id}" ]; then
			gdbus call --system --dest com.tuxedocomputers.tccd \
				--object-path /com/tuxedocomputers/tccd \
				--method com.tuxedocomputers.tccd.SetTempProfileById -- "${tcc_target_id}" >/dev/null 2>&1 || true
		fi
	else
		# Restore configured AC/battery default profile from /etc/tcc/settings
		if [ -f /etc/tcc/settings ] && command -v python3 >/dev/null 2>&1; then
			tcc_target_id=$(python3 - << 'PYEOF' 2>/dev/null
import json, glob
online_files = glob.glob("/sys/class/power_supply/*/online")
if online_files:
    on_ac = False
    for p in online_files:
        try:
            with open(p, "r") as f:
                if f.read().strip() == "1":
                    on_ac = True
                    break
        except Exception:
            pass
else:
    on_ac = True
try:
    with open("/etc/tcc/settings", "r", encoding="utf-8") as f:
        s = json.load(f)
    smap = s.get("stateMap", {})
    print(smap.get("power_ac" if on_ac else "power_bat", "__profile_max_performance__"))
except Exception:
    print("__profile_max_performance__")
PYEOF
)
		fi
		tcc_target_id="${tcc_target_id:-__profile_max_performance__}"
		gdbus call --system --dest com.tuxedocomputers.tccd \
			--object-path /com/tuxedocomputers/tccd \
			--method com.tuxedocomputers.tccd.SetTempProfileById -- "${tcc_target_id}" >/dev/null 2>&1 || true
	fi
elif command -v powerprofilesctl >/dev/null 2>&1 && systemctl is-active --quiet power-profiles-daemon.service 2>/dev/null; then
	if [ "${action}" = "start" ]; then
		powerprofilesctl set performance >/dev/null 2>&1 || true
	else
		powerprofilesctl set balanced >/dev/null 2>&1 || true
	fi
fi

# 3. Desktop notification (Freedesktop Notifications — GNOME, Plasma, Cinnamon, COSMIC, Hyprland)
if command -v notify-send >/dev/null 2>&1; then
	if [ "${action}" = "start" ]; then
		notify-send -a "GameMode" "GameMode: Custom-Perf & scx_lavd actifs" >/dev/null 2>&1 || true
	else
		notify-send -a "GameMode" "GameMode: Profil normal & scx_bpfland restaurés" >/dev/null 2>&1 || true
	fi
fi
exit 0
EOF
	chmod 755 "${target_root}/usr/local/bin/archx-gamemode-hook"

	cat << 'EOF' > "${target_root}/etc/gamemode.ini"
[general]
renice=10
ioprio=0
inhibit_screensaver=1
softrealtime=auto

[custom]
start=/bin/bash /usr/local/bin/archx-gamemode-hook start
end=/bin/bash /usr/local/bin/archx-gamemode-hook end
EOF

	# Steam Linux Download Booster (disables HTTP/2 bottleneck for multi-connection fiber speeds)
	mkdir -p "${target_root}/etc/skel/.steam/steam"
	cat << 'EOF' > "${target_root}/etc/skel/.steam/steam/steam_dev.cfg"
@nClientDownloadEnableHTTP2PlatformLinux 0
@fDownloadRateImprovementToAddAnotherConnection 1.0
EOF

	if [ -n "${target_user}" ] && [ -d "${target_root}/home/${target_user}" ]; then
		mkdir -p "${target_root}/home/${target_user}/.steam/steam"
		cp -f "${target_root}/etc/skel/.steam/steam/steam_dev.cfg" "${target_root}/home/${target_user}/.steam/steam/steam_dev.cfg"
		if [ -n "${target_root}" ]; then
			arch-chroot "${target_root}" chown -R "${target_user}:${target_user}" "/home/${target_user}/.steam" 2>/dev/null || true
		else
			chown -R "${target_user}:${target_user}" "/home/${target_user}/.steam" 2>/dev/null || true
		fi
	else
		for u_home in "${target_root}"/home/*; do
			if [ -d "${u_home}" ]; then
				local u_name
				u_name=$(basename "${u_home}")
				mkdir -p "${u_home}/.steam/steam"
				cp -f "${target_root}/etc/skel/.steam/steam/steam_dev.cfg" "${u_home}/.steam/steam/steam_dev.cfg"
				if [ -n "${target_root}" ]; then
					arch-chroot "${target_root}" chown -R "${u_name}:${u_name}" "/home/${u_name}/.steam" 2>/dev/null || true
				else
					chown -R "${u_name}:${u_name}" "${u_home}/.steam" 2>/dev/null || true
				fi
			fi
		done
	fi
}

configure_scx_loader(){
	local target_root="${1:-}"
	echo "Configuration de scx_loader (scx_bpfland en mode Auto, pilotable à chaud via scx-manager)..."
	if [ -n "${target_root}" ]; then
		for spkg in scx-scheds scx-tools scx-manager; do
			arch-chroot "${target_root}" pacman -S --needed --noconfirm "${spkg}" 2>/dev/null || true
		done
	else
		for spkg in scx-scheds scx-tools scx-manager; do
			pacman -S --needed --noconfirm "${spkg}" 2>/dev/null || true
		done
	fi
	mkdir -p "${target_root}/etc/scx_loader" "${target_root}/etc/polkit-1/rules.d"
	cat << 'EOF' > "${target_root}/etc/scx_loader/config.toml"
default_sched = "scx_bpfland"
default_mode = "Auto"
EOF
	cp -f "${target_root}/etc/scx_loader/config.toml" "${target_root}/etc/scx_loader.toml"

	# Allow wheel users to switch sched-ext profiles via scxctl (needed for GameMode start/end hooks)
	cat << 'EOF' > "${target_root}/etc/polkit-1/rules.d/50-archx-scx.rules"
polkit.addRule(function(action, subject) {
    if (action.id.indexOf("org.scx.loader.") === 0 && subject.isInGroup("wheel")) {
        return polkit.Result.YES;
    }
});
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl disable scx.service 2>/dev/null || true
		arch-chroot "${target_root}" systemctl enable scx_loader.service 2>/dev/null || true
	else
		systemctl disable --now scx.service 2>/dev/null || true
		systemctl enable --now scx_loader.service 2>/dev/null || true
	fi
}

# ------------------------------------------------------------------------------
# Intel Dynamic Tuning Technology (thermald) — Intel platforms only
# ------------------------------------------------------------------------------
configure_intel_thermald(){
	local target_root="${1:-}"
	local cpu_vendor
	cpu_vendor=$(grep -m1 "vendor_id" /proc/cpuinfo 2>/dev/null | awk '{print $3}')
	if [ "${cpu_vendor}" != "GenuineIntel" ]; then
		echo "thermald ignoré : processeur non-Intel détecté (${cpu_vendor:-inconnu})."
		return 0
	fi
	echo "Installation et activation de thermald (Intel Dynamic Tuning Technology, mode --adaptive)..."
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm thermald 2>/dev/null || true
	else
		pacman -S --needed --noconfirm thermald 2>/dev/null || true
	fi
	# Arrow Lake / Meteor Lake (e.g. Core Ultra 275HX CPU 6:198) require --adaptive mode
	mkdir -p "${target_root}/etc/systemd/system/thermald.service.d"
	cat << 'EOF' > "${target_root}/etc/systemd/system/thermald.service.d/10-archx-adaptive.conf"
[Service]
ExecStart=
ExecStart=/usr/bin/thermald --systemd --dbus-enable --adaptive
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable thermald.service 2>/dev/null || true
	else
		systemctl daemon-reload 2>/dev/null || true
		systemctl enable --now thermald.service 2>/dev/null || true
	fi
}

# ------------------------------------------------------------------------------
# PipeWire Audio Enhancements: EasyEffects (RNNoise) + Bluetooth LDAC HQ
# ------------------------------------------------------------------------------
configure_audio_easyeffects_bt(){
	local target_root="${1:-}"
	echo "Installation d'EasyEffects (anti-bruit micro RNNoise/LSP) et configuration Bluetooth LDAC HQ..."
	local audio_extra_pkgs="easyeffects lsp-plugins libldac"
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm ${audio_extra_pkgs} 2>/dev/null || true
		arch-chroot "${target_root}" pacman -S --needed --noconfirm rnnoise 2>/dev/null || true
	else
		pacman -S --needed --noconfirm ${audio_extra_pkgs} 2>/dev/null || true
		pacman -S --needed --noconfirm rnnoise 2>/dev/null || true
	fi

	mkdir -p "${target_root}/etc/pipewire/pipewire.conf.d" "${target_root}/etc/wireplumber/wireplumber.conf.d"
	cat << 'EOF' > "${target_root}/etc/pipewire/pipewire.conf.d/10-archx-audio.conf"
# Native multi-rate clock (avoid unnecessary 44.1/48/96 kHz resampling) & crackle-free gaming min-quantum
context.properties = {
    default.clock.allowed-rates = [ 44100 48000 88200 96000 ]
    default.clock.min-quantum   = 256
}
EOF
	cat << 'EOF' > "${target_root}/etc/wireplumber/wireplumber.conf.d/51-archx-bluez-hq.conf"
# Force high-quality LDAC (990kbps) on compatible Bluetooth audio devices
monitor.bluez.rules = [
  {
    matches = [
      {
        device.name = "~bluez_card.*"
      }
    ]
    actions = {
      update-props = {
        bluez5.a2dp.ldac.quality = "hq"
      }
    }
  }
]
EOF
}

# ------------------------------------------------------------------------------
# Local AI Lab Stack (Rootless Podman Quadlets: Ollama + Open WebUI + NVIDIA CDI)
# ------------------------------------------------------------------------------
install_podman_ai_quadlets(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	if [ -z "${target_user}" ]; then
		echo "ERREUR : Un utilisateur standard est requis pour déployer les Quadlets Podman rootless."
		return 1
	fi

	echo "Déploiement du Lab IA Locale (Podman Quadlets rootless : Ollama + Open WebUI + NVIDIA CDI) pour ${target_user}..."
	install_podman_nvidia_suite "${target_root}" "${target_user}"

	local qdir="${target_root}/home/${target_user}/.config/containers/systemd"
	mkdir -p "${qdir}" "${target_root}/home/${target_user}/.ollama" "${target_root}/home/${target_user}/.local/share/open-webui"

	cat << 'EOF' > "${qdir}/archx-ai.network"
[Network]
Driver=bridge
EOF

	cat << 'EOF' > "${qdir}/ollama.container"
[Unit]
Description=Ollama Local LLM Server (Podman CDI)
After=network-online.target

[Container]
Image=docker.io/ollama/ollama:latest
ContainerName=ollama
HostName=ollama
AddDevice=nvidia.com/gpu=all
Environment=NVIDIA_VISIBLE_DEVICES=all
Environment=NVIDIA_DRIVER_CAPABILITIES=compute,utility
Volume=%h/.ollama:/root/.ollama
Network=archx-ai.network
PublishPort=127.0.0.1:11434:11434
AutoUpdate=registry

[Service]
Restart=always
TimeoutStartSec=900

[Install]
WantedBy=default.target
EOF

	cat << 'EOF' > "${qdir}/open-webui.container"
[Unit]
Description=Open WebUI Frontend for Ollama (Podman)
After=ollama.service
Requires=ollama.service

[Container]
Image=ghcr.io/open-webui/open-webui:main
ContainerName=open-webui
HostName=open-webui
Environment=OLLAMA_BASE_URL=http://ollama:11434
Volume=%h/.local/share/open-webui:/app/backend/data
Network=archx-ai.network
PublishPort=127.0.0.1:3000:8080
AutoUpdate=registry

[Service]
Restart=always
TimeoutStartSec=900

[Install]
WantedBy=default.target
EOF

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" chown -R "${target_user}:${target_user}" \
			"/home/${target_user}/.config/containers" "/home/${target_user}/.ollama" "/home/${target_user}/.local/share/open-webui" 2>/dev/null || true
		arch-chroot "${target_root}" loginctl enable-linger "${target_user}" 2>/dev/null || true
	else
		chown -R "${target_user}:${target_user}" \
			"/home/${target_user}/.config/containers" "/home/${target_user}/.ollama" "/home/${target_user}/.local/share/open-webui" 2>/dev/null || true
		loginctl enable-linger "${target_user}" 2>/dev/null || true
		su - "${target_user}" -c "XDG_RUNTIME_DIR=/run/user/\$(id -u) systemctl --user daemon-reload && XDG_RUNTIME_DIR=/run/user/\$(id -u) systemctl --user start ollama.service open-webui.service" 2>/dev/null || true
	fi

	echo ""
	echo "Lab IA Locale configuré via Podman Quadlets !"
	echo "  - Ollama API : http://127.0.0.1:11434 (modèles stockés dans ~/.ollama)"
	echo "  - Open WebUI : http://127.0.0.1:3000  (données dans ~/.local/share/open-webui)"
	echo "  - Démarrage manuel utilisateur : systemctl --user daemon-reload && systemctl --user start open-webui.service"
}

# ------------------------------------------------------------------------------
# Quick Config & Package List Snapshot (archx --snapshot-pkglist)
# ------------------------------------------------------------------------------
export_archx_snapshot(){
	local host ts out_dir
	host=$(hostname 2>/dev/null || echo "archlinux")
	ts=$(date +%Y%m%d-%H%M%S)
	out_dir="${1:-/root/archx-snapshot-${host}-${ts}}"

	mkdir -p "${out_dir}"
	echo "=== Export du snapshot de configuration archx -> ${out_dir} ==="
	pacman -Qqen > "${out_dir}/pkglist-repo.txt" 2>/dev/null || true
	pacman -Qqem > "${out_dir}/pkglist-aur.txt" 2>/dev/null || true
	if command -v flatpak >/dev/null 2>&1; then
		flatpak list --app --columns=application > "${out_dir}/flatpak-apps.txt" 2>/dev/null || true
	fi
	if command -v dkms >/dev/null 2>&1; then
		dkms status > "${out_dir}/dkms-status.txt" 2>/dev/null || true
	fi
	uname -a > "${out_dir}/system-info.txt" 2>/dev/null || true
	cat /proc/cmdline >> "${out_dir}/system-info.txt" 2>/dev/null || true

	for cfg in /etc/tcc/settings /etc/tcc/profiles /etc/scx_loader/config.toml /etc/scx_loader.toml /etc/gamemode.ini /etc/mkinitcpio.conf /etc/fstab /etc/pacman.conf /etc/NetworkManager/conf.d/10-archx-wifi-powersave.conf; do
		if [ -f "${cfg}" ]; then
			cp -f "${cfg}" "${out_dir}/$(basename "${cfg}")" 2>/dev/null || true
		fi
	done

	echo "Snapshot exporté avec succès :"
	ls -lh "${out_dir}"
}

install_archx_to_target(){
	local target_root="${1:-/mnt}"
	echo "Installation globale d'archx dans ${target_root}/usr/local/bin/archx..."
	mkdir -p "${target_root}/usr/local/bin" "${target_root}/usr/local/lib/archx"
	if [ -f "${scriptdir}/archx" ]; then
		cp -f "${scriptdir}/archx" "${target_root}/usr/local/bin/archx"
		chmod 755 "${target_root}/usr/local/bin/archx"
	fi
	if [ -n "${libdir}" ] && [ -d "${libdir}" ]; then
		cp -rf "${libdir}/"* "${target_root}/usr/local/lib/archx/"
		chmod 755 "${target_root}/usr/local/lib/archx/"*.sh 2>/dev/null || true
	fi
	if [ -n "${assetsdir}" ] && [ -d "${assetsdir}" ]; then
		mkdir -p "${target_root}/usr/local/share/archx/assets"
		cp -rf "${assetsdir}/"* "${target_root}/usr/local/share/archx/assets/"
	fi
}

# Curated Kernel 7.3+ / CachyOS Perf & Lab Silent Boot parameters
ARCHX_PERF_KPARAMS="quiet splash loglevel=0 rd.udev.log_level=0 systemd.show_status=false vt.global_cursor_default=0 nowatchdog nmi_watchdog=0 zswap.enabled=0 mitigations=off ibt=off split_lock_detect=off rcutree.enable_rcu_lazy=1 pcie_aspm=off nvme_core.default_ps_max_latency_us=0 nvidia.NVreg_DynamicPowerManagement=0x00 nvidia-drm.modeset=1 nvidia-drm.fbdev=1"

configure_disable_ipv6_sysctl(){
	local target_root="${1:-}"
	echo "Désactivation propre d'IPv6 sur le réseau via sysctl (/etc/sysctl.d/99-disable-ipv6.conf, loopback ::1 préservé pour Podman/Cockpit/libvirt)..."
	mkdir -p "${target_root}/etc/sysctl.d"
	cat << 'EOF' > "${target_root}/etc/sysctl.d/99-disable-ipv6.conf"
# Disable IPv6 on all physical/virtual network interfaces while keeping ::1 loopback
# so Podman (netavark), Cockpit, libvirt and Avahi never fail on AF_INET6 loopback sockets
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 0
EOF
	if [ -z "${target_root}" ]; then
		sysctl -p /etc/sysctl.d/99-disable-ipv6.conf 2>/dev/null || true
	fi
}

configure_zram(){
	local target_root="${1:-}"
	echo "Configuration ZRAM Swap en RAM (zram-generator, lz4, swappiness=180)..."
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm zram-generator lz4 2>/dev/null || true
	else
		pacman -S --needed --noconfirm zram-generator lz4 2>/dev/null || true
	fi
	mkdir -p "${target_root}/etc/systemd" "${target_root}/etc/sysctl.d"
	cat << 'EOF' > "${target_root}/etc/systemd/zram-generator.conf"
[zram0]
zram-size = ram
compression-algorithm = lz4
swap-priority = 100
fs-type = swap
EOF
	cat << 'EOF' > "${target_root}/etc/sysctl.d/99-zram.conf"
vm.swappiness = 180
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.page-cluster = 0
EOF
	if [ -z "${target_root}" ]; then
		systemctl daemon-reload 2>/dev/null || true
		systemctl start systemd-zram-setup@zram0.service 2>/dev/null || true
		sysctl -p /etc/sysctl.d/99-zram.conf 2>/dev/null || true
	fi
}

append_kernel_cmdline(){
	local params="${1}"
	local target_root="${2:-}"
	[ -z "${params}" ] && return 0

	# 1. GRUB
	if [ -f "${target_root}/etc/default/grub" ]; then
		local modified="0"
		for kp in ${params}; do
			if ! grep "^GRUB_CMDLINE_LINUX_DEFAULT=" "${target_root}/etc/default/grub" | grep -q "${kp}"; then
				sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=\"\(.*\)\"/GRUB_CMDLINE_LINUX_DEFAULT=\"\1 ${kp}\"/" "${target_root}/etc/default/grub"
				sed -i '/^GRUB_CMDLINE_LINUX_DEFAULT=/ s/  */ /g' "${target_root}/etc/default/grub"
				modified="1"
			fi
		done
		if [ "${modified}" = "1" ] && [ -f "${target_root}/boot/grub/grub.cfg" ]; then
			if [ -n "${target_root}" ]; then
				arch-chroot "${target_root}" grub-mkconfig -o /boot/grub/grub.cfg 2>/dev/null || true
			else
				grub-mkconfig -o /boot/grub/grub.cfg 2>/dev/null || true
			fi
		fi
	fi

	# 2. systemd-boot
	if [ -d "${target_root}/boot/loader/entries" ]; then
		for entry in "${target_root}"/boot/loader/entries/*.conf; do
			if [ -f "${entry}" ]; then
				local is_fallback=0
				[[ "$(basename "${entry}")" == *fallback* ]] && is_fallback=1
				for kp in ${params}; do
					if [ "${is_fallback}" = "1" ] && { [ "${kp}" = "quiet" ] || [ "${kp}" = "splash" ]; }; then
						continue
					fi
					if ! grep "^options" "${entry}" | grep -q "${kp}"; then
						sed -i "/^options/ s/$/ ${kp}/" "${entry}"
					fi
				done
			fi
		done
	fi

	# 3. rEFInd
	if [ -f "${target_root}/boot/refind_linux.conf" ]; then
		for kp in ${params}; do
			if [ "${kp}" = "quiet" ] || [ "${kp}" = "splash" ]; then
				if ! head -n 1 "${target_root}/boot/refind_linux.conf" | grep -q "${kp}"; then
					sed -i "1 s|\"$| ${kp}\"|" "${target_root}/boot/refind_linux.conf"
				fi
			else
				if ! grep -q "${kp}" "${target_root}/boot/refind_linux.conf"; then
					sed -i "s|\"$| ${kp}\"|" "${target_root}/boot/refind_linux.conf"
				fi
			fi
		done
	fi

	# 4. Limine
	for limine_cfg in "${target_root}/boot/limine.conf" "${target_root}/boot/EFI/limine/limine.conf"; do
		if [ -f "${limine_cfg}" ]; then
			for kp in ${params}; do
				if [ "${kp}" = "quiet" ] || [ "${kp}" = "splash" ]; then
					if ! grep -m 1 "^    cmdline:" "${limine_cfg}" | grep -q "${kp}"; then
						sed -i "0,/^    cmdline:/ s/$/ ${kp}/" "${limine_cfg}"
					fi
				else
					if ! grep "^    cmdline:" "${limine_cfg}" | grep -q "${kp}"; then
						sed -i "/^    cmdline:/ s/$/ ${kp}/" "${limine_cfg}"
					fi
				fi
			done
		fi
	done
}

optimize_mkinitcpio_plymouth(){
	local target_root="${1:-}"
	local force_nvidia="${2:-0}"
	local mkconf="${target_root}/etc/mkinitcpio.conf"

	echo "Installation de Plymouth (spinner) et LZ4 + optimisation de ${mkconf}..."
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm plymouth lz4 2>/dev/null || true
	else
		pacman -S --needed --noconfirm plymouth lz4 2>/dev/null || true
	fi

	mkdir -p "${target_root}/etc/plymouth"
	cat << 'EOF' > "${target_root}/etc/plymouth/plymouthd.conf"
[Daemon]
Theme=spinner
ShowDelay=0
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" plymouth-set-default-theme spinner 2>/dev/null || true
	else
		plymouth-set-default-theme spinner 2>/dev/null || true
	fi

	if [ -f "${mkconf}" ]; then
		local modules_list="nvme"
		local has_nvidia="${force_nvidia}"
		if [ "${has_nvidia}" != "1" ]; then
			if find "${target_root}/usr/lib/modules" -name "nvidia.ko*" 2>/dev/null | grep -q "nvidia"; then
				has_nvidia="1"
			fi
		fi
		[ "${has_nvidia}" = "1" ] && modules_list="nvme nvidia nvidia_modeset nvidia_uvm nvidia_drm"

		local hooks_list="base systemd autodetect microcode modconf kms keyboard sd-vconsole plymouth block filesystems fsck"
		if grep -Eq '^HOOKS=.*(sd-encrypt|encrypt)' "${mkconf}" || [ "${luksroot:-0}" = "1" ] || [ "${luksdrive:-0}" = "1" ]; then
			hooks_list="base systemd autodetect microcode modconf kms keyboard sd-vconsole plymouth block sd-encrypt filesystems fsck"
		fi

		if grep -q "^MODULES=" "${mkconf}"; then
			sed -i "s|^MODULES=.*|MODULES=(${modules_list})|" "${mkconf}"
		else
			echo "MODULES=(${modules_list})" >> "${mkconf}"
		fi
		if grep -q "^HOOKS=" "${mkconf}"; then
			sed -i "s|^HOOKS=.*|HOOKS=(${hooks_list})|" "${mkconf}"
		else
			echo "HOOKS=(${hooks_list})" >> "${mkconf}"
		fi
		if grep -q "^COMPRESSION=" "${mkconf}"; then
			sed -i 's|^COMPRESSION=.*|COMPRESSION="lz4"|' "${mkconf}"
		else
			echo 'COMPRESSION="lz4"' >> "${mkconf}"
		fi
		if grep -q "^COMPRESSION_OPTIONS=" "${mkconf}"; then
			sed -i 's|^COMPRESSION_OPTIONS=.*|COMPRESSION_OPTIONS=(-1)|' "${mkconf}"
		else
			echo 'COMPRESSION_OPTIONS=(-1)' >> "${mkconf}"
		fi
		if grep -q "^MODULES_DECOMPRESS=" "${mkconf}"; then
			sed -i 's|^MODULES_DECOMPRESS=.*|MODULES_DECOMPRESS="yes"|' "${mkconf}"
		else
			echo 'MODULES_DECOMPRESS="yes"' >> "${mkconf}"
		fi

		append_kernel_cmdline "quiet splash" "${target_root}"

		echo "Régénération des initramfs (mkinitcpio -P)..."
		if [ -n "${target_root}" ]; then
			arch-chroot "${target_root}" mkinitcpio -P
		else
			mkinitcpio -P
		fi
	fi
}

configure_wifi_fr_iwd(){
	local target_root="${1:-}"
	echo "Configuration Wi-Fi France (WIRELESS_REGDOM=FR) & backend iwd pour NetworkManager..."
	mkdir -p "${target_root}/etc/conf.d" "${target_root}/etc/NetworkManager/conf.d"

	if [ -f "${target_root}/etc/conf.d/wireless-regdom" ]; then
		sed -i 's/^#WIRELESS_REGDOM="FR"/WIRELESS_REGDOM="FR"/' "${target_root}/etc/conf.d/wireless-regdom"
		grep -q '^WIRELESS_REGDOM="FR"' "${target_root}/etc/conf.d/wireless-regdom" || echo 'WIRELESS_REGDOM="FR"' >> "${target_root}/etc/conf.d/wireless-regdom"
	else
		echo 'WIRELESS_REGDOM="FR"' > "${target_root}/etc/conf.d/wireless-regdom"
	fi

	cat << 'EOF' > "${target_root}/etc/NetworkManager/conf.d/wifi_backend.conf"
[device]
wifi.backend=iwd
EOF

	# Disable aggressive Wi-Fi power saving to prevent latency spikes / SSH & gaming jitter
	cat << 'EOF' > "${target_root}/etc/NetworkManager/conf.d/10-archx-wifi-powersave.conf"
[connection]
wifi.powersave = 2
EOF

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable iwd.service 2>/dev/null || true
		arch-chroot "${target_root}" systemctl disable wpa_supplicant.service 2>/dev/null || true
		arch-chroot "${target_root}" systemctl mask wpa_supplicant.service 2>/dev/null || true
	else
		systemctl enable iwd.service 2>/dev/null || true
		systemctl disable wpa_supplicant.service 2>/dev/null || true
		systemctl mask wpa_supplicant.service 2>/dev/null || true
	fi
}

configure_dnsmasq_cache(){
	local target_root="${1:-}"
	echo "Configuration du cache DNS local dnsmasq via NetworkManager (127.0.0.1, cache 10000, compatible libvirt virbr0)..."
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm dnsmasq 2>/dev/null || true
		arch-chroot "${target_root}" systemctl disable dnsmasq.service systemd-resolved.service 2>/dev/null || true
	else
		pacman -S --needed --noconfirm dnsmasq 2>/dev/null || true
		systemctl disable --now dnsmasq.service systemd-resolved.service 2>/dev/null || true
	fi

	mkdir -p "${target_root}/etc/NetworkManager/conf.d" "${target_root}/etc/NetworkManager/dnsmasq.d"
	cat << 'EOF' > "${target_root}/etc/NetworkManager/conf.d/00-dnsmasq.conf"
[main]
dns=dnsmasq
EOF

	cat << 'EOF' > "${target_root}/etc/NetworkManager/dnsmasq.d/00-archx-cache.conf"
# High-speed local DNS cache (Steam, web, pacman) managed by NetworkManager
# NetworkManager spawns dnsmasq with --listen-address=127.0.0.1 and --bind-dynamic
# (do NOT add bind-interfaces here, as it conflicts with --bind-dynamic in NM 1.58+)
except-interface=virbr0
cache-size=10000
neg-ttl=60
min-cache-ttl=300
all-servers
server=1.1.1.1
server=9.9.9.9
EOF

	# Ensure /etc/resolv.conf is not stuck pointing to systemd-resolved stub
	if [ -L "${target_root}/etc/resolv.conf" ]; then
		rm -f "${target_root}/etc/resolv.conf"
	fi
	if [ -z "${target_root}" ]; then
		systemctl restart NetworkManager.service 2>/dev/null || true
	fi
}

configure_firewall_ufw(){
	local target_root="${1:-}"
	echo "Installation et configuration du pare-feu UFW (deny incoming + LAN + Cockpit 9090 + libvirt virbr0)..."
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm ufw 2>/dev/null || true
		arch-chroot "${target_root}" systemctl enable ufw.service 2>/dev/null || true
		arch-chroot "${target_root}" ufw default deny incoming 2>/dev/null || true
		arch-chroot "${target_root}" ufw default allow outgoing 2>/dev/null || true
		arch-chroot "${target_root}" ufw allow 5353/udp comment "mDNS/Avahi" 2>/dev/null || true
		arch-chroot "${target_root}" ufw allow 1714:1764/tcp comment "KDEConnect/GSConnect" 2>/dev/null || true
		arch-chroot "${target_root}" ufw allow 1714:1764/udp comment "KDEConnect/GSConnect" 2>/dev/null || true
		arch-chroot "${target_root}" ufw allow 53317/tcp comment "LocalSend" 2>/dev/null || true
		arch-chroot "${target_root}" ufw allow 53317/udp comment "LocalSend" 2>/dev/null || true
		arch-chroot "${target_root}" ufw allow 9090/tcp comment "Cockpit Web UI" 2>/dev/null || true
		arch-chroot "${target_root}" ufw allow in on virbr0 2>/dev/null || true
		arch-chroot "${target_root}" ufw route allow in on virbr0 2>/dev/null || true
		arch-chroot "${target_root}" ufw route allow out on virbr0 2>/dev/null || true
		if [ -f "${target_root}/etc/default/ufw" ]; then
			sed -i 's/^DEFAULT_FORWARD_POLICY="DROP"/DEFAULT_FORWARD_POLICY="ACCEPT"/' "${target_root}/etc/default/ufw"
		fi
		if [ -f "${target_root}/etc/ufw/ufw.conf" ]; then
			sed -i 's/^ENABLED=no/ENABLED=yes/' "${target_root}/etc/ufw/ufw.conf"
		fi
	else
		pacman -S --needed --noconfirm ufw 2>/dev/null || true
		systemctl enable ufw.service 2>/dev/null || true
		ufw default deny incoming 2>/dev/null || true
		ufw default allow outgoing 2>/dev/null || true
		ufw allow 5353/udp comment "mDNS/Avahi" 2>/dev/null || true
		ufw allow 1714:1764/tcp comment "KDEConnect/GSConnect" 2>/dev/null || true
		ufw allow 1714:1764/udp comment "KDEConnect/GSConnect" 2>/dev/null || true
		ufw allow 53317/tcp comment "LocalSend" 2>/dev/null || true
		ufw allow 53317/udp comment "LocalSend" 2>/dev/null || true
		ufw allow 9090/tcp comment "Cockpit Web UI" 2>/dev/null || true
		ufw allow in on virbr0 2>/dev/null || true
		ufw route allow in on virbr0 2>/dev/null || true
		ufw route allow out on virbr0 2>/dev/null || true
		if [ -f /etc/default/ufw ]; then
			sed -i 's/^DEFAULT_FORWARD_POLICY="DROP"/DEFAULT_FORWARD_POLICY="ACCEPT"/' /etc/default/ufw
		fi
		ufw --force enable 2>/dev/null || true
	fi
}

install_cachy_update_and_replacements(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	echo "Synchronisation des remplacements CachyOS (zlib-ng-compat) et installation de cachy-update..."

	if [ -n "${target_root}" ]; then
		if grep -q "\[cachyos" "${target_root}/etc/pacman.conf" 2>/dev/null; then
			yes | arch-chroot "${target_root}" pacman -S --needed zlib-ng-compat lib32-zlib-ng-compat 2>/dev/null || true
		fi
		if ! arch-chroot "${target_root}" pacman -S --needed --noconfirm cachy-update 2>/dev/null; then
			if [ -n "${target_user}" ]; then
				arch-chroot "${target_root}" su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' cachy-update" 2>/dev/null || true
			fi
		fi
	else
		if grep -q "\[cachyos" /etc/pacman.conf 2>/dev/null; then
			yes | pacman -S --needed zlib-ng-compat lib32-zlib-ng-compat 2>/dev/null || true
		fi
		if ! pacman -S --needed --noconfirm cachy-update 2>/dev/null; then
			if [ -n "${target_user}" ]; then
				install_aur_pkgs_local "${target_user}" cachy-update 2>/dev/null || true
			fi
		fi
	fi
}

configure_chromium_wayland_flags(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	local flag_files=("chrome-flags.conf" "vivaldi-flags.conf")

	mkdir -p "${target_root}/etc/skel/.config"
	for ff in "${flag_files[@]}"; do
		local skel_f="${target_root}/etc/skel/.config/${ff}"
		touch "${skel_f}"
		grep -q -- '--ozone-platform-hint=' "${skel_f}" 2>/dev/null || echo '--ozone-platform-hint=auto' >> "${skel_f}"
	done

	local user_homes=()
	if [ -n "${target_user}" ] && [ -d "${target_root}/home/${target_user}" ]; then
		user_homes=("${target_root}/home/${target_user}")
	else
		for u_home in "${target_root}"/home/*; do
			[ -d "${u_home}" ] && user_homes+=("${u_home}")
		done
	fi

	for u_home in "${user_homes[@]}"; do
		local u_name
		u_name=$(basename "${u_home}")
		mkdir -p "${u_home}/.config"
		for ff in "${flag_files[@]}"; do
			local uf="${u_home}/.config/${ff}"
			touch "${uf}"
			grep -q -- '--ozone-platform-hint=' "${uf}" 2>/dev/null || echo '--ozone-platform-hint=auto' >> "${uf}"
			if [ -n "${target_root}" ]; then
				arch-chroot "${target_root}" chown "${u_name}:${u_name}" "/home/${u_name}/.config/${ff}" 2>/dev/null || true
			else
				chown "${u_name}:${u_name}" "${uf}" 2>/dev/null || true
			fi
		done
	done
}

configure_desktop_env_vars(){
	local target_root="${1:-}"
	local has_nvidia="${2:-0}"
	mkdir -p "${target_root}/etc"
	touch "${target_root}/etc/environment"
	sed -i '/^ELECTRON_OZONE_PLATFORM_HINT=/d' "${target_root}/etc/environment" 2>/dev/null || true
	echo 'ELECTRON_OZONE_PLATFORM_HINT=auto' >> "${target_root}/etc/environment"
	if [ "${has_nvidia}" = "1" ]; then
		sed -i '/^NVD_BACKEND=/d' "${target_root}/etc/environment" 2>/dev/null || true
		echo 'NVD_BACKEND=direct' >> "${target_root}/etc/environment"
	fi
	configure_chromium_wayland_flags "${target_root}" ""
}

configure_nvidia_unlimited_shader_cache(){
	local target_root="${1:-}"
	mkdir -p "${target_root}/etc"
	touch "${target_root}/etc/environment"
	sed -i '/^__GL_SHADER_DISK_CACHE/d' "${target_root}/etc/environment" 2>/dev/null || true
	cat << 'EOF' >> "${target_root}/etc/environment"
__GL_SHADER_DISK_CACHE=1
__GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1
__GL_SHADER_DISK_CACHE_SIZE=1000000000000
EOF
	for env_file in "${target_root}"/usr/lib/environment.d/*cachyos*.conf "${target_root}"/etc/environment.d/*.conf; do
		if [ -f "${env_file}" ]; then
			sed -i 's/^__GL_SHADER_DISK_CACHE_SIZE=.*/__GL_SHADER_DISK_CACHE_SIZE=1000000000000/' "${env_file}" 2>/dev/null || true
		fi
	done
	configure_desktop_env_vars "${target_root}" "1"
}

configure_fastfetch_bashrc(){
	local target_root="${1:-}"
	local ff_snippet='
# Autostart fastfetch on interactive shell launch
if [[ $- == *i* ]] && command -v fastfetch >/dev/null 2>&1; then
    fastfetch
fi'
	mkdir -p "${target_root}/etc/skel"
	# Remove any system-wide fastfetch entry from /etc/bash.bashrc to prevent double execution
	if [ -f "${target_root}/etc/bash.bashrc" ]; then
		sed -i '/# Autostart fastfetch on interactive shell launch/,/^fi$/d' "${target_root}/etc/bash.bashrc" 2>/dev/null || true
	fi
	for rc in "${target_root}/etc/skel/.bashrc" "${target_root}/root/.bashrc"; do
		touch "${rc}"
		grep -q "Autostart fastfetch" "${rc}" || echo "${ff_snippet}" >> "${rc}"
	done
	for u_home in "${target_root}"/home/*; do
		if [ -d "${u_home}" ]; then
			local u_name
			u_name=$(basename "${u_home}")
			touch "${u_home}/.bashrc"
			grep -q "Autostart fastfetch" "${u_home}/.bashrc" || echo "${ff_snippet}" >> "${u_home}/.bashrc"
			if [ -n "${target_root}" ]; then
				arch-chroot "${target_root}" chown "${u_name}:${u_name}" "/home/${u_name}/.bashrc" 2>/dev/null || true
			else
				chown "${u_name}:${u_name}" "${u_home}/.bashrc" 2>/dev/null || true
			fi
		fi
	done
}

configure_tuxedo_tcc_defaults(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	echo "Configuration TUXEDO Control Center (batterie Reduced capacity ~90%, rétroéclairage OS, profil gaming Custom-Perf, autostart +5s)..."

	# 1. Helper script + first-boot service to patch /etc/tcc/settings and clone hardware-native Custom-Perf profile
	mkdir -p "${target_root}/usr/local/bin" "${target_root}/etc/systemd/system"
	cat << 'EOF' > "${target_root}/usr/local/bin/archx-tcc-configure"
#!/bin/bash
for _ in $(seq 1 20); do
	[ -f /etc/tcc/settings ] && break
	sleep 1
done
sleep 2

# Query live tccd D-Bus BEFORE stopping it so we can clone the hardware-native Max Performance profile
RAW_PROFILES=""
if command -v gdbus >/dev/null 2>&1; then
	for _ in $(seq 1 10); do
		RAW_PROFILES=$(gdbus call --system --dest com.tuxedocomputers.tccd \
			--object-path /com/tuxedocomputers/tccd \
			--method com.tuxedocomputers.tccd.GetProfilesJSON 2>/dev/null || true)
		[ -n "${RAW_PROFILES}" ] && break
		sleep 1
	done
fi

systemctl stop tccd.service 2>/dev/null || true
mkdir -p /etc/tcc

if [ -f /etc/tcc/settings ]; then
	cp -f /etc/tcc/settings /etc/tcc/settings.bak
	if command -v python3 >/dev/null 2>&1; then
		python3 - << 'PYEOF'
import json
p = "/etc/tcc/settings"
try:
    with open(p, "r", encoding="utf-8") as f:
        data = json.load(f)
except Exception:
    data = {}
data["keyboardBacklightControlEnabled"] = False
data["chargingProfile"] = "balanced"
with open(p, "w", encoding="utf-8") as f:
    json.dump(data, f, separators=(",", ":"))
PYEOF
	else
		sed -i 's/"keyboardBacklightControlEnabled":[[:space:]]*true/"keyboardBacklightControlEnabled": false/g' /etc/tcc/settings
		sed -i 's/"chargingProfile":[[:space:]]*"[^"]*"/"chargingProfile": "balanced"/g' /etc/tcc/settings
	fi
fi

# Create hardware-adapted Custom-Perf profile (cloned from __profile_max_performance__) if absent
if [ -n "${RAW_PROFILES}" ] && command -v python3 >/dev/null 2>&1; then
	RAW_PROFILES="${RAW_PROFILES}" python3 - << 'PYEOF'
import os, ast, json, copy

profiles_path = "/etc/tcc/profiles"
existing = []
if os.path.isfile(profiles_path):
    try:
        with open(profiles_path, "r", encoding="utf-8") as f:
            loaded = json.load(f)
            if isinstance(loaded, list):
                existing = loaded
    except Exception:
        existing = []

if any(isinstance(p, dict) and p.get("name", "").lower() in ("custom-perf", "custom_perf") for p in existing):
    raise SystemExit(0)

raw = os.environ.get("RAW_PROFILES", "").strip()
try:
    parsed_tuple = ast.literal_eval(raw)
    all_profiles = json.loads(parsed_tuple[0])
except Exception:
    raise SystemExit(0)

base = None
for cand_id in ("__profile_max_performance__", "__default_custom_profile__"):
    for p in all_profiles:
        if isinstance(p, dict) and p.get("id") == cand_id:
            base = copy.deepcopy(p)
            break
    if base is not None:
        break
if base is None and all_profiles:
    base = copy.deepcopy(all_profiles[-1])
if base is None:
    raise SystemExit(0)

base["id"] = "archx_custom_perf"
base["name"] = "Custom-Perf"
base["description"] = "Unleashed performance governor with proactive Freezy cooling (45-90% fan) for GameMode."
base.setdefault("cpu", {})["useMaxPerfGov"] = True
fan = base.setdefault("fan", {})
fan["useControl"] = True
fan["fanProfile"] = "Freezy"
fan["minimumFanspeed"] = 45
fan["maximumFanspeed"] = 90
fan.setdefault("offsetFanspeed", 0)

existing.append(base)
with open(profiles_path, "w", encoding="utf-8") as f:
    json.dump(existing, f, separators=(",", ":"))
PYEOF
fi

systemctl start tccd.service 2>/dev/null || true
touch /var/lib/archx-tcc-configured
EOF
	chmod 755 "${target_root}/usr/local/bin/archx-tcc-configure"

	cat << 'EOF' > "${target_root}/etc/systemd/system/archx-tcc-setup.service"
[Unit]
Description=Apply archx TUXEDO Control Center settings (Reduced capacity & OS keyboard backlight)
After=tccd.service
Wants=tccd.service
ConditionPathExists=!/var/lib/archx-tcc-configured

[Service]
Type=oneshot
ExecStart=/usr/local/bin/archx-tcc-configure

[Install]
WantedBy=multi-user.target
EOF

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable archx-tcc-setup.service 2>/dev/null || true
	else
		systemctl enable archx-tcc-setup.service 2>/dev/null || true
		[ -f /etc/tcc/settings ] && /usr/local/bin/archx-tcc-configure || true
	fi

	# 2. Deterministic TUXEDO Control Center tray launcher (waits for tccd D-Bus readiness before starting tray)
	cat << 'EOF' > "${target_root}/usr/local/bin/archx-tcc-tray"
#!/bin/bash
# Wait for tccd D-Bus service readiness (up to 20s) to avoid race conditions at boot/first-login
if command -v gdbus >/dev/null 2>&1; then
	for _ in $(seq 1 20); do
		if gdbus call --system --dest com.tuxedocomputers.tccd \
			--object-path /com/tuxedocomputers/tccd \
			--method com.tuxedocomputers.tccd.GetProfilesJSON >/dev/null 2>&1; then
			break
		fi
		sleep 1
	done
fi
# Brief pause so desktop StatusNotifier / AppIndicator tray watcher is ready
sleep 2
if [ -x /usr/bin/tuxedo-control-center ]; then
	exec /usr/bin/tuxedo-control-center --tray
elif [ -x /opt/tuxedo-control-center/tuxedo-control-center ]; then
	exec /opt/tuxedo-control-center/tuxedo-control-center --tray
fi
EOF
	chmod 755 "${target_root}/usr/local/bin/archx-tcc-tray"

	local tcc_desktop_name="tuxedo-control-center-tray.desktop"
	local tcc_src=""
	for candidate in "${target_root}"/etc/xdg/autostart/*tuxedo*.desktop "${target_root}"/etc/xdg/autostart/*tcc*.desktop; do
		if [ -f "${candidate}" ]; then
			tcc_src="${candidate}"
			tcc_desktop_name=$(basename "${candidate}")
			break
		fi
	done

	local dirs=("${target_root}/etc/skel/.config/autostart")
	[ -n "${target_user}" ] && dirs+=("${target_root}/home/${target_user}/.config/autostart")

	for adir in "${dirs[@]}"; do
		mkdir -p "${adir}"
		if [ -n "${tcc_src}" ]; then
			cp -f "${tcc_src}" "${adir}/${tcc_desktop_name}"
			sed -i 's|^Exec=.*|Exec=/usr/local/bin/archx-tcc-tray|' "${adir}/${tcc_desktop_name}"
		else
			cat << 'EOF' > "${adir}/${tcc_desktop_name}"
[Desktop Entry]
Name=TUXEDO Control Center
Comment=Tray icon for TUXEDO Control Center
Exec=/usr/local/bin/archx-tcc-tray
Terminal=false
Type=Application
Icon=tuxedo-control-center
Categories=System;TrayIcon
EOF
		fi
	done

	if [ -n "${target_user}" ]; then
		if [ -n "${target_root}" ]; then
			arch-chroot "${target_root}" chown -R "${target_user}:${target_user}" "/home/${target_user}/.config/autostart" 2>/dev/null || true
		else
			chown -R "${target_user}:${target_user}" "/home/${target_user}/.config/autostart" 2>/dev/null || true
		fi
	fi
}

apply_keyboard_and_locale(){
	local target_root="${1:-}"
	local xkb="${2:-fr}"
	local loc="${3:-fr_FR.UTF-8}"

	mkdir -p "${target_root}/etc/X11/xorg.conf.d" "${target_root}/etc/xdg" "${target_root}/etc/skel/.config" \
		"${target_root}/etc/dconf/profile" "${target_root}/etc/dconf/db/local.d"

	if [ -f "${target_root}/etc/locale.gen" ]; then
		sed -i "s/^#\(${loc} UTF-8\)/\1/" "${target_root}/etc/locale.gen"
		sed -i 's/^#\(en_US.UTF-8 UTF-8\)/\1/' "${target_root}/etc/locale.gen"
		if [ -n "${target_root}" ]; then
			arch-chroot "${target_root}" locale-gen 2>/dev/null || true
		else
			locale-gen 2>/dev/null || true
		fi
	fi

	cat << EOF > "${target_root}/etc/locale.conf"
LANG=${loc}
LC_ALL=
LANGUAGE=${loc%%.*}:${loc%%_*}
EOF
	cat << EOF > "${target_root}/etc/vconsole.conf"
KEYMAP=${xkb}
FONT=lat1-16
EOF
	cat << EOF > "${target_root}/etc/X11/xorg.conf.d/00-keyboard.conf"
Section "InputClass"
        Identifier "system-keyboard"
        MatchIsKeyboard "on"
        Option "XkbLayout" "${xkb}"
EndSection
EOF
	cat << EOF > "${target_root}/etc/xdg/kxkbrc"
[Layout]
DisplayNames=
LayoutList=${xkb}
LayoutLoopCount=-1
Model=pc105
Options=
ResetOldOptions=false
ShowFlag=false
ShowLabel=true
ShowLayoutIndicator=true
ShowSingle=false
SwitchMode=Global
Use=true
VariantList=
EOF
	cat << EOF > "${target_root}/etc/xdg/plasma-localerc"
[Formats]
LANG=${loc}

[Translations]
LANGUAGE=${loc%%.*}:${loc%%_*}
EOF
	cp -f "${target_root}/etc/xdg/kxkbrc" "${target_root}/etc/skel/.config/kxkbrc"
	cp -f "${target_root}/etc/xdg/plasma-localerc" "${target_root}/etc/skel/.config/plasma-localerc"

	cat << 'EOF' > "${target_root}/etc/dconf/profile/user"
user-db:user
system-db:local
EOF
	cat << EOF > "${target_root}/etc/dconf/db/local.d/00-keyboard"
[org/gnome/desktop/input-sources]
sources=[('xkb', '${xkb}')]
mru-sources=[('xkb', '${xkb}')]
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" dconf update 2>/dev/null || true
	else
		dconf update 2>/dev/null || true
	fi
}

# ------------------------------------------------------------------------------
# Live / Installed Self-Update from GitHub (preserves user presets)
# ------------------------------------------------------------------------------
self_update_archx(){
	local repo_url="https://github.com/opentux/archfi-modernized/archive/refs/heads/master.tar.gz"
	local tmp_dir="/tmp/archx-update"
	echo "=== Mise à jour d'archx depuis GitHub (master) ==="
	rm -rf "${tmp_dir}"
	mkdir -p "${tmp_dir}"

	if ! curl -fsSL "${repo_url}" -o "${tmp_dir}/master.tar.gz"; then
		echo "ERREUR : Échec du téléchargement depuis GitHub (vérifiez votre connexion Internet)."
		rm -rf "${tmp_dir}"
		return 1
	fi

	tar -xzf "${tmp_dir}/master.tar.gz" -C "${tmp_dir}" || {
		echo "ERREUR : Échec de l'extraction de l'archive."
		rm -rf "${tmp_dir}"
		return 1
	}

	local src_dir="${tmp_dir}/archfi-modernized-master"
	if [ ! -f "${src_dir}/archx" ] || [ ! -d "${src_dir}/lib" ]; then
		echo "ERREUR : Structure d'archive archx invalide."
		rm -rf "${tmp_dir}"
		return 1
	fi

	# Validate Bash syntax before replacing any live files
	for s in "${src_dir}/archx" "${src_dir}/lib/"*.sh; do
		if ! bash -n "${s}"; then
			echo "ERREUR : Échec de validation syntaxique sur $(basename "${s}") — mise à jour annulée."
			rm -rf "${tmp_dir}"
			return 1
		fi
	done

	sed -i 's/\r$//' "${src_dir}/archx" "${src_dir}/lib/"*.sh
	chmod 755 "${src_dir}/archx" "${src_dir}/lib/"*.sh

	# Update installed global paths and/or current script directory
	if [ -f "/usr/local/bin/archx" ] || [ "${scriptdir}" = "/usr/local/bin" ]; then
		install -Dm755 "${src_dir}/archx" /usr/local/bin/archx
		mkdir -p /usr/local/lib/archx
		cp -rf "${src_dir}/lib/"* /usr/local/lib/archx/
		chmod 755 /usr/local/lib/archx/*.sh
		if [ -d "${src_dir}/assets" ]; then
			mkdir -p /usr/local/share/archx/assets
			cp -rf "${src_dir}/assets/"* /usr/local/share/archx/assets/
		fi
	fi
	if [ "${scriptdir}" != "/usr/local/bin" ] && [ -w "${scriptdir}/archx" ]; then
		cp -f "${src_dir}/archx" "${scriptdir}/archx"
		chmod 755 "${scriptdir}/archx"
		mkdir -p "${scriptdir}/lib"
		cp -rf "${src_dir}/lib/"* "${scriptdir}/lib/"
		chmod 755 "${scriptdir}/lib/"*.sh
		if [ -d "${src_dir}/assets" ]; then
			mkdir -p "${scriptdir}/assets"
			cp -rf "${src_dir}/assets/"* "${scriptdir}/assets/"
		fi
	fi

	rm -rf "${tmp_dir}"
	echo "archx mis à jour avec succès depuis GitHub !"
	return 0
}

# ------------------------------------------------------------------------------
# Shared Flatpak Installer + First-Boot GPU Runtime Sync Service
# ------------------------------------------------------------------------------
install_flatpaks_and_gpu_service(){
	local target_root="${1}"
	shift
	local apps=("$@")
	[ "${#apps[@]}" -eq 0 ] && return 0

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
		if ! arch-chroot "${target_root}" flatpak install --system --noninteractive -y flathub "${apps[@]}" 2>/dev/null; then
			for fp_app in "${apps[@]}"; do
				arch-chroot "${target_root}" flatpak install --system --noninteractive -y flathub "${fp_app}" 2>/dev/null || true
			done
		fi
	else
		flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
		if ! flatpak install --system --noninteractive -y flathub "${apps[@]}" 2>/dev/null; then
			for fp_app in "${apps[@]}"; do
				flatpak install --system --noninteractive -y flathub "${fp_app}" 2>/dev/null || true
			done
		fi
	fi

	# First-boot service to pull matching Flatpak NVIDIA/VA-API GPU runtimes once the real GPU driver is active
	mkdir -p "${target_root}/etc/systemd/system"
	cat << 'EOF' > "${target_root}/etc/systemd/system/archx-flatpak-gpu.service"
[Unit]
Description=Install matching Flatpak NVIDIA and VA-API GPU runtimes on first boot
After=network-online.target
Wants=network-online.target
ConditionPathExists=!/var/lib/archx-flatpak-gpu-done

[Service]
Type=oneshot
ExecStart=/usr/bin/flatpak update --system --noninteractive -y
ExecStartPost=/usr/bin/touch /var/lib/archx-flatpak-gpu-done

[Install]
WantedBy=multi-user.target
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable archx-flatpak-gpu.service 2>/dev/null || true
	else
		systemctl enable archx-flatpak-gpu.service 2>/dev/null || true
	fi
}

# ------------------------------------------------------------------------------
# Optional Btrfs Snapper Setup (strictly skipped on non-Btrfs or nodatacow/nodatasum)
# ------------------------------------------------------------------------------
configure_snapper_root(){
	local target_root="${1:-}"
	local fstab="${target_root}/etc/fstab"
	local root_fs=""

	if [ -n "${target_root}" ]; then
		root_fs=$(findmnt -n -o FSTYPE "${target_root}" 2>/dev/null || true)
	else
		root_fs=$(findmnt -n -o FSTYPE / 2>/dev/null || true)
	fi

	if [ "${root_fs}" != "btrfs" ]; then
		echo "Snapper ignoré : la partition racine n'est pas en Btrfs (${root_fs:-inconnu})."
		return 0
	fi
	if [[ "${btrfs_opts:-}" == *"nodatacow"* ]] || [[ "${btrfs_opts:-}" == *"nodatasum"* ]] || \
	   grep -Eq '[[:space:]]/[[:space:]]+btrfs[[:space:]]+.*(nodatacow|nodatasum)' "${fstab}" 2>/dev/null; then
		echo "Snapper ignoré : mode Lab nodatacow/nodatasum actif sur la racine Btrfs."
		return 0
	fi

	echo "Installation et configuration de Snapper + snap-pac (rétention optimisée)..."
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm snapper snap-pac btrfs-assistant 2>/dev/null || \
		arch-chroot "${target_root}" pacman -S --needed --noconfirm snapper snap-pac 2>/dev/null || true
	else
		pacman -S --needed --noconfirm snapper snap-pac btrfs-assistant 2>/dev/null || \
		pacman -S --needed --noconfirm snapper snap-pac 2>/dev/null || true
	fi

	# Helper script to initialize Snapper root config cleanly once D-Bus is running
	mkdir -p "${target_root}/usr/local/bin" "${target_root}/etc/systemd/system"
	cat << 'EOF' > "${target_root}/usr/local/bin/archx-snapper-init"
#!/bin/bash
set -e
[ -f /etc/snapper/configs/root ] && { touch /var/lib/archx-snapper-done; exit 0; }
if findmnt -n /.snapshots >/dev/null 2>&1; then
	umount /.snapshots
	rmdir /.snapshots 2>/dev/null || true
fi
snapper -c root create-config /
btrfs subvolume delete /.snapshots 2>/dev/null || rm -rf /.snapshots
mkdir -p /.snapshots
mount -a 2>/dev/null || true
chmod 750 /.snapshots
sed -i \
	-e 's/^TIMELINE_LIMIT_HOURLY=.*/TIMELINE_LIMIT_HOURLY="5"/' \
	-e 's/^TIMELINE_LIMIT_DAILY=.*/TIMELINE_LIMIT_DAILY="5"/' \
	-e 's/^TIMELINE_LIMIT_WEEKLY=.*/TIMELINE_LIMIT_WEEKLY="2"/' \
	-e 's/^TIMELINE_LIMIT_MONTHLY=.*/TIMELINE_LIMIT_MONTHLY="1"/' \
	-e 's/^TIMELINE_LIMIT_YEARLY=.*/TIMELINE_LIMIT_YEARLY="0"/' \
	-e 's/^NUMBER_LIMIT=.*/NUMBER_LIMIT="15"/' \
	-e 's/^NUMBER_LIMIT_IMPORTANT=.*/NUMBER_LIMIT_IMPORTANT="10"/' \
	/etc/snapper/configs/root
systemctl enable --now snapper-timeline.timer snapper-cleanup.timer 2>/dev/null || true
touch /var/lib/archx-snapper-done
EOF
	chmod 755 "${target_root}/usr/local/bin/archx-snapper-init"

	cat << 'EOF' > "${target_root}/etc/systemd/system/archx-snapper-setup.service"
[Unit]
Description=Initialize Btrfs Snapper root configuration on first boot
After=local-fs.target dbus.service
ConditionPathExists=!/var/lib/archx-snapper-done

[Service]
Type=oneshot
ExecStart=/usr/local/bin/archx-snapper-init

[Install]
WantedBy=multi-user.target
EOF

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable archx-snapper-setup.service snapper-timeline.timer snapper-cleanup.timer 2>/dev/null || true
	else
		if [ ! -f /etc/snapper/configs/root ]; then
			/usr/local/bin/archx-snapper-init || true
		fi
		systemctl enable --now snapper-timeline.timer snapper-cleanup.timer 2>/dev/null || true
	fi
}

# ------------------------------------------------------------------------------
# Optional UEFI Secure Boot Setup with sbctl (Custom keys + Microsoft certs)
# ------------------------------------------------------------------------------
configure_secure_boot_sbctl(){
	echo "=== Configuration Secure Boot UEFI (sbctl) ==="
	pacman -S --needed --noconfirm sbctl || return 1

	echo ""
	sbctl status || true
	echo ""

	if ! sbctl status 2>/dev/null | grep -qiE "Setup Mode:.*Enabled"; then
		echo "ATTENTION : Le firmware UEFI n'est PAS en 'Setup Mode'."
		echo "Pour enrôler vos propres clés Secure Boot :"
		echo "  1. Redémarrez dans le BIOS/UEFI -> section Security / Secure Boot."
		echo "  2. Effacez les clés d'usine ('Clear Secure Boot Keys' / 'Reset to Setup Mode')."
		echo "  3. Redémarrez sur Arch Linux et relancez ce menu (sudo archx --post)."
		return 1
	fi

	echo "Création des clés Secure Boot personnalisées..."
	sbctl create-keys || true

	echo "Enrôlement des clés (+ certificats Microsoft pour compatibilité GPU Option ROM & Windows)..."
	sbctl enroll-keys --microsoft || {
		echo "ERREUR : Échec de l'enrôlement des clés sbctl."
		return 1
	}

	echo "Signature des bootloaders UEFI et noyaux Linux présents dans /boot..."
	local sign_targets=(
		/boot/EFI/refind/refind_x64.efi
		/boot/EFI/systemd/systemd-bootx64.efi
		/boot/EFI/BOOT/BOOTX64.EFI
		/boot/EFI/limine/BOOTX64.EFI
		/boot/EFI/GRUB/grubx64.efi
	)
	for bin in "${sign_targets[@]}" /boot/EFI/refind/drivers_x64/*.efi /boot/vmlinuz-*; do
		# Preserve official CachyOS/Epic signature on linux-cachyos-eac (managed via eac-setup)
		[[ "${bin}" == *linux-cachyos-eac* ]] && continue
		if [ -f "${bin}" ]; then
			echo "  -> sbctl sign -s ${bin}"
			sbctl sign -s "${bin}" || true
		fi
	done

	echo ""
	echo "Vérification finale (sbctl verify) :"
	sbctl verify || true
	echo ""
	echo "Note : Le hook Pacman natif de sbctl re-signera automatiquement vos noyaux et bootloaders lors des mises à jour."
	echo "Vous pouvez maintenant réactiver Secure Boot dans votre firmware UEFI au prochain redémarrage."
	return 0
}

# ------------------------------------------------------------------------------
# Optional CachyOS Easy Anti-Cheat Linux v2 Kernel (linux-cachyos-eac)
# ------------------------------------------------------------------------------
configure_cachyos_eac_v2(){
	echo "=== Configuration CachyOS Easy Anti-Cheat Linux v2 (linux-cachyos-eac) ==="
	if ! grep -q '^\[cachyos' /etc/pacman.conf 2>/dev/null; then
		echo "ERREUR : Les dépôts CachyOS ne sont pas activés dans /etc/pacman.conf."
		echo "Activez d'abord le dépôt CachyOS depuis le menu CachyOS avant d'installer linux-cachyos-eac."
		return 1
	fi

	echo ""
	echo "Vérification des prérequis matériels EAC Linux v2 :"
	if [ -c /dev/tpmrm0 ]; then
		echo "  [ OK ] TPM 2.0 détecté (/dev/tpmrm0)"
	else
		echo "  [WARN] TPM 2.0 (/dev/tpmrm0) non détecté — activez fTPM/PTT dans le BIOS."
	fi
	if [ -d /sys/kernel/iommu_groups ] && [ -n "$(ls -A /sys/kernel/iommu_groups 2>/dev/null)" ]; then
		echo "  [ OK ] IOMMU actif (/sys/kernel/iommu_groups)"
	else
		echo "  [WARN] IOMMU inactif — activez VT-d / AMD-Vi dans le BIOS et ajoutez intel_iommu=on / amd_iommu=on."
	fi
	if command -v sbctl >/dev/null 2>&1 && sbctl status 2>/dev/null | grep -qiE "Secure Boot:.*Enabled"; then
		echo "  [ OK ] Secure Boot actif"
	else
		echo "  [WARN] Secure Boot inactif — EAC v2 requiert un noyau signé avec Secure Boot activé."
	fi
	echo ""

	local eac_pkgs=(linux-cachyos-eac)
	if pacman -Si linux-cachyos-eac-headers &>/dev/null; then
		eac_pkgs+=(linux-cachyos-eac-headers)
	fi
	if lspci 2>/dev/null | grep -iq "NVIDIA"; then
		if pacman -Si linux-cachyos-eac-nvidia-open &>/dev/null; then
			eac_pkgs+=(linux-cachyos-eac-nvidia-open)
		elif pacman -Si linux-cachyos-eac-nvidia &>/dev/null; then
			eac_pkgs+=(linux-cachyos-eac-nvidia)
		fi
	fi
	if pacman -Si eac-status &>/dev/null; then
		eac_pkgs+=(eac-status)
	fi

	echo "Installation des paquets : ${eac_pkgs[*]}..."
	pacman -Sy --needed --noconfirm "${eac_pkgs[@]}" || {
		echo "ERREUR : Impossible d'installer linux-cachyos-eac (vérifiez que le paquet existe dans vos dépôts CachyOS actifs)."
		return 1
	}

	# Do NOT re-sign linux-cachyos-eac with personal sbctl keys: EAC v2 requires the official CachyOS/Epic boot chain managed by eac-setup
	if command -v eac-setup >/dev/null 2>&1; then
		echo ""
		echo "Exécution de l'assistant officiel CachyOS (eac-setup)..."
		eac-setup || true
	else
		echo ""
		echo "Note : 'eac-setup' (fourni par cachyos-settings) est introuvable. Mettez à jour cachyos-settings puis lancez 'sudo eac-setup'."
	fi
	if command -v eac-status >/dev/null 2>&1; then
		echo ""
		echo "Diagnostic eac-status :"
		eac-status || true
	fi
	echo ""
	echo "Note importante (Kernel Lockdown EAC v2) :"
	echo "  • Les modules DKMS non signés (ex: tuxedo-drivers-dkms, xpadneo-dkms) ne chargent pas sous linux-cachyos-eac."
	echo "  • Conservez votre noyau linux-cachyos au quotidien et utilisez 'sudo eac-setup boot' pour démarrer ponctuellement sur EAC v2."
	return 0
}

# ------------------------------------------------------------------------------
# Live ISO Rescue Chroot Helper (archx --chroot — Auto Btrfs @ / LUKS / ESP)
# ------------------------------------------------------------------------------
launch_rescue_chroot(){
	check_uefi_mode
	local live_disk
	live_disk=$(get_live_usb_disk)

	local items options=()
	items=$(lsblk -p -n -l -o NAME,TYPE,SIZE,FSTYPE,LABEL,PARTLABEL -e 7,11 2>/dev/null | awk '$2=="part" || $2=="crypt"')
	local IFS_ORIG="${IFS}"
	IFS=$'\n'
	for line in ${items}; do
		local p_name p_parent p_rest
		p_name=$(echo "${line}" | awk '{print $1}')
		p_parent=$(get_parent_disk "${p_name}")
		if [ -n "${live_disk}" ] && [ "${p_parent}" = "${live_disk}" ]; then
			continue
		fi
		p_rest=$(echo "${line}" | awk '{$1=""; sub(/^ +/, ""); print}')
		options+=("${p_name}" "${p_rest}")
	done
	IFS="${IFS_ORIG}"

	if [ "${#options[@]}" -eq 0 ]; then
		dialog --backtitle "${apptitle}" --title "${txtchrootmenu:-Chroot Rescue}" \
			--msgbox "${txtnopartsavail:-No partition available.}" 0 0
		return 1
	fi

	local chosen_root
	chosen_root=$(dialog --backtitle "${apptitle}" --title "${txtchrootmenu:-Chroot Rescue}" \
		--menu "${txtchrootprompt:-Select the Arch Linux ROOT partition to mount into /mnt:}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	[ "$?" != "0" ] || [ -z "${chosen_root}" ] && return 1

	clear
	umount -R /mnt 2>/dev/null || true

	local target_dev="${chosen_root}"
	local opened_luks=0
	local fstype
	fstype=$(blkid -s TYPE -o value "${target_dev}" 2>/dev/null || true)
	if [ "${fstype}" = "crypto_LUKS" ]; then
		echo "Déverrouillage de la partition LUKS ${target_dev} -> /dev/mapper/archx_rescue..."
		cryptsetup open "${target_dev}" archx_rescue || { pressanykey; return 1; }
		target_dev="/dev/mapper/archx_rescue"
		opened_luks=1
		fstype=$(blkid -s TYPE -o value "${target_dev}" 2>/dev/null || true)
	fi

	mkdir -p /mnt
	if [ "${fstype}" = "btrfs" ]; then
		echo "Montage Btrfs (${target_dev}) — détection du sous-volume @..."
		if mount -o subvol=@ "${target_dev}" /mnt 2>/dev/null; then
			echo "  -> Sous-volume @ monté sur /mnt."
		else
			mount "${target_dev}" /mnt || { echo "ERREUR : Échec du montage de ${target_dev}."; pressanykey; return 1; }
		fi
	else
		mount "${target_dev}" /mnt || { echo "ERREUR : Échec du montage de ${target_dev}."; pressanykey; return 1; }
	fi

	# Auto-mount /boot (and /home or other subvolumes) from the installed system's /etc/fstab
	if [ -f /mnt/etc/fstab ]; then
		local esp_spec
		esp_spec=$(awk '$2=="/boot" || $2=="/efi" {print $1; exit}' /mnt/etc/fstab 2>/dev/null || true)
		local esp_mp
		esp_mp=$(awk '$2=="/boot" || $2=="/efi" {print $2; exit}' /mnt/etc/fstab 2>/dev/null || true)
		if [ -n "${esp_spec}" ] && [ -n "${esp_mp}" ]; then
			mkdir -p "/mnt${esp_mp}"
			if mount "${esp_spec}" "/mnt${esp_mp}" 2>/dev/null; then
				echo "  -> Partition EFI (${esp_spec}) montée automatiquement sur /mnt${esp_mp}."
			fi
		fi
	fi

	echo ""
	echo "=============================================================================="
	echo " ARCHX RESCUE CHROOT (/mnt -> ${target_dev})"
	echo "=============================================================================="
	echo " Commandes de dépannage utiles :"
	echo "   • mkinitcpio -P                           (régénérer les initramfs)"
	echo "   • efibootmgr -v                           (vérifier BootOrder UEFI)"
	echo "   • refind-install                          (réinstaller rEFInd)"
	echo "   • grub-mkconfig -o /boot/grub/grub.cfg    (régénérer GRUB)"
	echo "   • pacman -Syu                             (mettre à jour les paquets)"
	echo " Tapez 'exit' (ou Ctrl+D) pour quitter et démonter /mnt proprement."
	echo "=============================================================================="
	echo ""
	arch-chroot /mnt || true

	echo ""
	echo "Démontage propre de /mnt..."
	umount -R /mnt 2>/dev/null || true
	if [ "${opened_luks}" = "1" ]; then
		cryptsetup close archx_rescue 2>/dev/null || true
	fi
	echo "Chroot terminé et démonté."
	pressanykey
	return 0
}

# ------------------------------------------------------------------------------
# Virtualization (QEMU/KVM + Virt-Manager + swtpm) & Podman ONLY + NVIDIA CDI
# ------------------------------------------------------------------------------
install_kvm_libvirt_suite(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	local with_gnome_boxes="${3:-0}"

	echo "Installation de la suite Virtualisation QEMU/KVM + libvirt + virt-manager + virtiofsd + bridge/NAT virbr0 + swtpm..."
	local kvm_core="qemu-full libvirt virt-manager virt-viewer virtiofsd edk2-ovmf dnsmasq vde2 openbsd-netcat dmidecode swtpm iptables nftables"
	local kvm_extras="libguestfs libvirt-dbus"
	[ "${with_gnome_boxes}" = "1" ] && kvm_extras="${kvm_extras} gnome-boxes"

	if [ -n "${target_root}" ]; then
		if ! arch-chroot "${target_root}" pacman -S --needed --noconfirm ${kvm_core} 2>/dev/null; then
			for kp in ${kvm_core}; do
				arch-chroot "${target_root}" pacman -S --needed --noconfirm "${kp}" 2>/dev/null || true
			done
		fi
		for ke in ${kvm_extras}; do
			arch-chroot "${target_root}" pacman -S --needed --noconfirm "${ke}" 2>/dev/null || true
		done
	else
		if ! pacman -S --needed --noconfirm ${kvm_core} 2>/dev/null; then
			for kp in ${kvm_core}; do
				pacman -S --needed --noconfirm "${kp}" 2>/dev/null || true
			done
		fi
		for ke in ${kvm_extras}; do
			pacman -S --needed --noconfirm "${ke}" 2>/dev/null || true
		done
	fi

	# 1. Configure libvirtd group socket & iptables (nft backend) firewall (compatible with UFW)
	if [ -f "${target_root}/etc/libvirt/libvirtd.conf" ]; then
		sed -i 's/^#unix_sock_group = "libvirt"/unix_sock_group = "libvirt"/' "${target_root}/etc/libvirt/libvirtd.conf"
		sed -i 's/^#unix_sock_rw_perms = "0770"/unix_sock_rw_perms = "0770"/' "${target_root}/etc/libvirt/libvirtd.conf"
	fi
	mkdir -p "${target_root}/etc/libvirt" "${target_root}/etc/qemu" "${target_root}/etc/sysctl.d"
	if [ -f "${target_root}/etc/libvirt/network.conf" ]; then
		sed -i 's/^#*firewall_backend\s*=.*/firewall_backend = "iptables"/' "${target_root}/etc/libvirt/network.conf"
		grep -q '^firewall_backend' "${target_root}/etc/libvirt/network.conf" || echo 'firewall_backend = "iptables"' >> "${target_root}/etc/libvirt/network.conf"
	else
		echo 'firewall_backend = "iptables"' > "${target_root}/etc/libvirt/network.conf"
	fi

	# 2. QEMU bridge helper permissions & Btrfs NoCOW attribute on VM images directory
	mkdir -p "${target_root}/var/lib/libvirt/images"
	if [ "$(stat -f -c '%T' "${target_root}/var/lib/libvirt/images" 2>/dev/null || true)" = "btrfs" ]; then
		chattr +C "${target_root}/var/lib/libvirt/images" 2>/dev/null || true
	fi
	cat << 'EOF' > "${target_root}/etc/qemu/bridge.conf"
allow virbr0
allow br0
EOF
	chmod 640 "${target_root}/etc/qemu/bridge.conf"
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" chown root:kvm /etc/qemu/bridge.conf 2>/dev/null || true
	else
		chown root:kvm /etc/qemu/bridge.conf 2>/dev/null || true
	fi

	# 3. Enable IPv4 forwarding for VM NAT/bridges
	cat << 'EOF' > "${target_root}/etc/sysctl.d/99-libvirt-bridge.conf"
net.ipv4.ip_forward = 1
EOF

	# 4. Guarantee default NAT bridge network (virbr0) XML exists and is autostarted
	mkdir -p "${target_root}/etc/libvirt/qemu/networks/autostart"
	if [ ! -f "${target_root}/etc/libvirt/qemu/networks/default.xml" ]; then
		cat << 'EOF' > "${target_root}/etc/libvirt/qemu/networks/default.xml"
<network>
  <name>default</name>
  <forward mode='nat'/>
  <bridge name='virbr0' stp='on' delay='0'/>
  <ip address='192.168.122.1' netmask='255.255.255.0'>
    <dhcp>
      <range start='192.168.122.2' end='192.168.122.254'/>
    </dhcp>
  </ip>
</network>
EOF
	fi
	ln -sf ../default.xml "${target_root}/etc/libvirt/qemu/networks/autostart/default.xml"

	# 5. First-boot oneshot service to ensure virbr0 default bridge is defined & active on boot
	mkdir -p "${target_root}/etc/systemd/system"
	cat << 'EOF' > "${target_root}/etc/systemd/system/archx-libvirt-net.service"
[Unit]
Description=Ensure libvirt default NAT bridge (virbr0) is active
After=libvirtd.service network.target
Wants=libvirtd.service

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'virsh net-info default >/dev/null 2>&1 || virsh net-define /etc/libvirt/qemu/networks/default.xml; virsh net-autostart default || true; virsh net-start default || true'

[Install]
WantedBy=multi-user.target
EOF

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable libvirtd.service libvirtd.socket libvirtd-ro.socket libvirtd-admin.socket archx-libvirt-net.service 2>/dev/null || true
		if [ -n "${target_user}" ]; then
			arch-chroot "${target_root}" usermod -aG libvirt,kvm "${target_user}" 2>/dev/null || true
		fi
	else
		sysctl -p /etc/sysctl.d/99-libvirt-bridge.conf 2>/dev/null || true
		systemctl enable --now libvirtd.service 2>/dev/null || true
		systemctl enable archx-libvirt-net.service 2>/dev/null || true
		virsh net-info default >/dev/null 2>&1 || virsh net-define /etc/libvirt/qemu/networks/default.xml 2>/dev/null || true
		virsh net-autostart default 2>/dev/null || true
		virsh net-start default 2>/dev/null || true
		if [ -n "${target_user}" ]; then
			usermod -aG libvirt,kvm "${target_user}" 2>/dev/null || true
		fi
	fi
}

install_cockpit_suite(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	echo "Installation de Cockpit (cockpit-machines, cockpit-packagekit, cockpit-pacman, cockpit-podman, cockpit-storaged)..."

	local cockpit_pkgs="cockpit cockpit-machines cockpit-packagekit cockpit-pacman cockpit-podman cockpit-storaged packagekit"
	for cpkg in ${cockpit_pkgs}; do
		if [ -n "${target_root}" ]; then
			if ! arch-chroot "${target_root}" pacman -S --needed --noconfirm "${cpkg}" 2>/dev/null; then
				if [ -n "${target_user}" ]; then
					arch-chroot "${target_root}" su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' ${cpkg}" 2>/dev/null || true
				fi
			fi
		else
			if ! pacman -S --needed --noconfirm "${cpkg}" 2>/dev/null; then
				if [ -n "${target_user}" ]; then
					install_aur_pkgs_local "${target_user}" "${cpkg}" 2>/dev/null || true
				fi
			fi
		fi
	done

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable cockpit.socket 2>/dev/null || true
		if [ -n "${target_user}" ]; then
			arch-chroot "${target_root}" usermod -aG wheel,libvirt,kvm "${target_user}" 2>/dev/null || true
		fi
	else
		systemctl enable --now cockpit.socket 2>/dev/null || true
		if [ -n "${target_user}" ]; then
			usermod -aG wheel,libvirt,kvm "${target_user}" 2>/dev/null || true
		fi
	fi
}

install_vmware_workstation_suite(){
	local target_root="${1:-}"
	local target_user="${2:-}"
	echo "Installation de VMware Workstation (vmware-keymaps + vmware-workstation + services réseau & USB)..."

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm dkms fuse2 pcsclite gtkmm3 2>/dev/null || true
		for vpkg in vmware-keymaps vmware-workstation; do
			if ! arch-chroot "${target_root}" pacman -S --needed --noconfirm "${vpkg}" 2>/dev/null; then
				if [ -n "${target_user}" ]; then
					arch-chroot "${target_root}" su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' ${vpkg}" 2>/dev/null || true
				fi
			fi
		done
		arch-chroot "${target_root}" systemctl enable vmware-networks-configuration.service 2>/dev/null || true
		arch-chroot "${target_root}" systemctl enable vmware-networks.service 2>/dev/null || true
		arch-chroot "${target_root}" systemctl enable vmware-usbarbitrator.service 2>/dev/null || true
	else
		pacman -S --needed --noconfirm dkms fuse2 pcsclite gtkmm3 2>/dev/null || true
		for vpkg in vmware-keymaps vmware-workstation; do
			if ! pacman -S --needed --noconfirm "${vpkg}" 2>/dev/null; then
				if [ -n "${target_user}" ]; then
					install_aur_pkgs_local "${target_user}" "${vpkg}" 2>/dev/null || true
				fi
			fi
		done
		systemctl enable --now vmware-networks-configuration.service 2>/dev/null || true
		systemctl enable --now vmware-networks.service 2>/dev/null || true
		systemctl enable --now vmware-usbarbitrator.service 2>/dev/null || true
	fi
}

install_podman_nvidia_suite(){
	local target_root="${1:-}"
	local target_user="${2:-}"

	echo "Installation de Podman (uniquement, sans Docker) + toolbox + distrobox + nvidia-container-toolkit (CDI GPU RTX / CUDA)..."
	local podman_pkgs="podman podman-compose buildah skopeo toolbox distrobox slirp4netns fuse-overlayfs netavark aardvark-dns nvidia-container-toolkit"

	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" pacman -S --needed --noconfirm ${podman_pkgs} 2>/dev/null || \
		arch-chroot "${target_root}" pacman -S --needed --noconfirm podman podman-compose toolbox distrobox slirp4netns fuse-overlayfs nvidia-container-toolkit 2>/dev/null || true
	else
		pacman -S --needed --noconfirm ${podman_pkgs} 2>/dev/null || \
		pacman -S --needed --noconfirm podman podman-compose toolbox distrobox slirp4netns fuse-overlayfs nvidia-container-toolkit 2>/dev/null || true
	fi

	if [ -n "${target_user}" ]; then
		touch "${target_root}/etc/subuid" "${target_root}/etc/subgid"
		grep -q "^${target_user}:" "${target_root}/etc/subuid" || echo "${target_user}:100000:65536" >> "${target_root}/etc/subuid"
		grep -q "^${target_user}:" "${target_root}/etc/subgid" || echo "${target_user}:100000:65536" >> "${target_root}/etc/subgid"
	fi

	mkdir -p "${target_root}/etc/cdi" "${target_root}/etc/pacman.d/hooks" "${target_root}/etc/systemd/system"
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml 2>/dev/null || true
	else
		nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml 2>/dev/null || true
	fi

	cat << 'EOF' > "${target_root}/etc/pacman.d/hooks/nvidia-cdi.hook"
[Trigger]
Operation=Install
Operation=Upgrade
Type=Package
Target=nvidia-utils
Target=nvidia-open
Target=nvidia-open-dkms
Target=linux-cachyos-nvidia-open
Target=nvidia-container-toolkit

[Action]
Description=Regenerating NVIDIA Container Toolkit CDI spec for Podman...
When=PostTransaction
Exec=/usr/bin/nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml
EOF

	cat << 'EOF' > "${target_root}/etc/systemd/system/nvidia-cdi-generate.service"
[Unit]
Description=Generate NVIDIA CDI specification for Podman on first boot
ConditionPathExists=!/var/lib/nvidia-cdi-generated
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/bin/nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml
ExecStartPost=/usr/bin/touch /var/lib/nvidia-cdi-generated

[Install]
WantedBy=multi-user.target
EOF
	if [ -n "${target_root}" ]; then
		arch-chroot "${target_root}" systemctl enable nvidia-cdi-generate.service 2>/dev/null || true
	else
		systemctl enable nvidia-cdi-generate.service 2>/dev/null || true
	fi
}

# ------------------------------------------------------------------------------
# AUR Helper (yay) & Regular User Helpers (Host / Chroot)
# ------------------------------------------------------------------------------
check_regular_user(){
	target_user=$(awk -F: '$3 >= 1000 && $3 < 60000 && $1 != "nobody" {print $1; exit}' /etc/passwd)
	if [ -z "${target_user}" ]; then
		dialog --backtitle "${apptitle}" --title "Info" --msgbox "${txtuserrequired}" 0 0
		return 1
	fi
	return 0
}

install_yay_local(){
	local user="${1}"
	if command -v yay >/dev/null 2>&1; then
		echo "yay est déjà installé."
		return 0
	fi
	if pacman -S --needed --noconfirm yay 2>/dev/null; then
		return 0
	fi

	echo "Compilation de yay-bin pour ${user}..."
	pacman -S --needed --noconfirm git base-devel
	local sudoers_temp="/etc/sudoers.d/99-archx-temp"
	local had_temp="0"
	if [ ! -f "/etc/sudoers.d/${user}" ]; then
		echo "${user} ALL=(ALL:ALL) NOPASSWD: ALL" > "${sudoers_temp}"
		chmod 440 "${sudoers_temp}"
		had_temp="1"
	fi
	su - "${user}" -c "
		rm -rf /tmp/yay-bin
		git clone https://aur.archlinux.org/yay-bin.git /tmp/yay-bin
		cd /tmp/yay-bin
		makepkg -si --noconfirm
		rm -rf /tmp/yay-bin
	"
	local rc=$?
	[ "${had_temp}" = "1" ] && rm -f "${sudoers_temp}"
	return ${rc}
}

install_aur_pkgs_local(){
	local user="${1}"
	shift
	local pkgs="$*"
	install_yay_local "${user}" || return 1
	local sudoers_temp="/etc/sudoers.d/99-archx-temp"
	local had_temp="0"
	if [ ! -f "/etc/sudoers.d/${user}" ]; then
		echo "${user} ALL=(ALL:ALL) NOPASSWD: ALL" > "${sudoers_temp}"
		chmod 440 "${sudoers_temp}"
		had_temp="1"
	fi
	su - "${user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' ${pkgs}"
	local rc=$?
	[ "${had_temp}" = "1" ] && rm -f "${sudoers_temp}"
	return ${rc}
}

# ------------------------------------------------------------------------------
# System Health & Stack Verification (archx --check / --diag)
# ------------------------------------------------------------------------------
run_archx_diagnostics(){
	local c_ok='\033[1;32m[ OK ]\033[0m'
	local c_warn='\033[1;33m[WARN]\033[0m'
	local c_info='\033[1;36m[INFO]\033[0m'

	echo "=============================================================================="
	echo " archx --check — Diagnostic complet du système ($(hostname 2>/dev/null || echo localhost))"
	echo "=============================================================================="

	# 1. CachyOS Repos Priority & Key Packages Provenance
	local line_cachy line_core
	line_cachy=$(grep -n '^\[cachyos' /etc/pacman.conf 2>/dev/null | head -n 1 | cut -d: -f1)
	line_core=$(grep -n '^\[core\]' /etc/pacman.conf 2>/dev/null | head -n 1 | cut -d: -f1)
	if [ -n "${line_cachy}" ] && [ -n "${line_core}" ] && [ "${line_cachy}" -lt "${line_core}" ]; then
		printf " %b Priorité dépôts CachyOS : en tête de /etc/pacman.conf (ligne %s < [core] %s)\n" "${c_ok}" "${line_cachy}" "${line_core}"
	else
		printf " %b Priorité dépôts CachyOS : non détecté avant [core] dans /etc/pacman.conf\n" "${c_warn}"
	fi
	for pkg_chk in linux-cachyos mutter nvidia-utils cachyos-packageinstaller cachy-update lsfg-vk paru yay; do
		if pacman -Q "${pkg_chk}" &>/dev/null; then
			local pver
			pver=$(pacman -Q "${pkg_chk}" 2>/dev/null)
			printf " %b Paquet : %s\n" "${c_info}" "${pver}"
		fi
	done

	# 2. Kernel & Cmdline
	printf " %b Noyau actif : %s\n" "${c_info}" "$(uname -r)"
	local cmdline
	cmdline=$(cat /proc/cmdline 2>/dev/null || true)
	local missing_kp=""
	for kp in zswap.enabled=0 mitigations=off ibt=off pcie_aspm=off nvidia-drm.modeset=1; do
		[[ "${cmdline}" == *"${kp}"* ]] || missing_kp+="${kp} "
	done
	if [ -z "${missing_kp}" ]; then
		printf " %b Paramètres noyau Perf/Lab clés tous actifs dans /proc/cmdline\n" "${c_ok}"
	else
		printf " %b Paramètres noyau absents de /proc/cmdline : %s\n" "${c_warn}" "${missing_kp}"
	fi

	# 3. ZRAM LZ4
	if [ -b /dev/zram0 ]; then
		local z_algo z_size
		z_algo=$(cat /sys/block/zram0/comp_algorithm 2>/dev/null | grep -o '\[[^]]*\]' | tr -d '[]')
		z_size=$(zramctl --noheadings --output DISKSIZE /dev/zram0 2>/dev/null | tr -d ' ')
		if [ "${z_algo}" = "lz4" ]; then
			printf " %b ZRAM actif : /dev/zram0 (%s, algo=%s)\n" "${c_ok}" "${z_size:-?}" "${z_algo}"
		else
			printf " %b ZRAM actif mais algorithme=%s (attendu: lz4)\n" "${c_warn}" "${z_algo:-?}"
		fi
	else
		printf " %b ZRAM (/dev/zram0) non actif\n" "${c_warn}"
	fi

	# 4. I/O Scheduler (adios on NVMe/SSD)
	local sched_found=0
	for blk in /sys/block/nvme* /sys/block/sd*; do
		[ -f "${blk}/queue/scheduler" ] || continue
		local bname rot cur_sched
		bname=$(basename "${blk}")
		rot=$(cat "${blk}/queue/rotational" 2>/dev/null || echo 1)
		cur_sched=$(cat "${blk}/queue/scheduler" 2>/dev/null | grep -o '\[[^]]*\]' | tr -d '[]')
		if [ "${rot}" = "0" ]; then
			sched_found=1
			if [ "${cur_sched}" = "adios" ]; then
				printf " %b I/O Scheduler %s (NVMe/SSD) : %s\n" "${c_ok}" "${bname}" "${cur_sched}"
			else
				printf " %b I/O Scheduler %s (NVMe/SSD) : %s (attendu: adios)\n" "${c_warn}" "${bname}" "${cur_sched:-?}"
			fi
		fi
	done
	[ "${sched_found}" = "0" ] && printf " %b Aucun disque NVMe/SSD détecté pour vérification scheduler\n" "${c_info}"

	# 5. Network: TCP BBR & IPv6 Sysctl
	local tcp_cc ipv6_all ipv6_lo
	tcp_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "?")
	ipv6_all=$(sysctl -n net.ipv6.conf.all.disable_ipv6 2>/dev/null || echo "?")
	ipv6_lo=$(sysctl -n net.ipv6.conf.lo.disable_ipv6 2>/dev/null || echo "?")
	if [ "${tcp_cc}" = "bbr" ]; then
		printf " %b Réseau TCP Congestion Control : %s\n" "${c_ok}" "${tcp_cc}"
	else
		printf " %b Réseau TCP Congestion Control : %s (attendu: bbr)\n" "${c_warn}" "${tcp_cc}"
	fi
	if [ "${ipv6_all}" = "1" ] && [ "${ipv6_lo}" = "0" ]; then
		printf " %b IPv6 Sysctl : désactivé réseau (all=1), loopback ::1 préservé (lo=0)\n" "${c_ok}"
	else
		printf " %b IPv6 Sysctl : all=%s, lo=%s\n" "${c_info}" "${ipv6_all}" "${ipv6_lo}"
	fi
	if [ -f /etc/NetworkManager/conf.d/10-archx-wifi-powersave.conf ]; then
		printf " %b Wi-Fi Power Save : désactivé (wifi.powersave = 2, latence stable)\n" "${c_ok}"
	fi
	if [ -f /etc/NetworkManager/conf.d/00-dnsmasq.conf ] && grep -q '127\.0\.0\.1' /etc/resolv.conf 2>/dev/null; then
		printf " %b Cache DNS local (dnsmasq/NM) : actif sur 127.0.0.1 (cache=10000, virbr0 isolé)\n" "${c_ok}"
	else
		printf " %b Cache DNS local (dnsmasq/NM) : non actif dans /etc/resolv.conf\n" "${c_warn}"
	fi

	# 6. sched-ext (scx_loader) & journald limit
	if systemctl is-active --quiet scx_loader.service 2>/dev/null; then
		local scx_ops
		scx_ops=$(cat /sys/kernel/sched_ext/root/ops 2>/dev/null || echo "en attente")
		printf " %b scx_loader.service actif (scheduler actif : %s)\n" "${c_ok}" "${scx_ops}"
	else
		printf " %b scx_loader.service inactif\n" "${c_warn}"
	fi
	if [ -f /etc/systemd/journald.conf.d/00-archx-size.conf ]; then
		printf " %b Limite journald : configurée (200M max)\n" "${c_ok}"
	else
		printf " %b Limite journald : non configurée\n" "${c_info}"
	fi
	if systemctl is-active --quiet earlyoom.service 2>/dev/null; then
		printf " %b Protection anti-freeze (earlyoom) : active\n" "${c_ok}"
	else
		printf " %b Protection anti-freeze (earlyoom) : inactive\n" "${c_info}"
	fi
	if [ -f /etc/gamemode.ini ]; then
		printf " %b Gamemode (/etc/gamemode.ini) : configuré (renice=10, ioprio=0, archx-gamemode-hook scx+TCC)\n" "${c_ok}"
	fi
	if [ -x /usr/local/bin/archx-game ]; then
		printf " %b Wrapper Gaming (archx-game) : installé (/usr/local/bin/archx-game)\n" "${c_ok}"
	fi
	if grep -m1 "vendor_id" /proc/cpuinfo 2>/dev/null | grep -q "GenuineIntel"; then
		if systemctl is-active --quiet thermald.service 2>/dev/null; then
			printf " %b Intel thermald (DTT) : actif\n" "${c_ok}"
		else
			printf " %b Intel thermald (DTT) : inactif ou non installé\n" "${c_info}"
		fi
	fi
	if [ -f /etc/skel/.steam/steam/steam_dev.cfg ]; then
		printf " %b Steam Download Booster (steam_dev.cfg) : présent\n" "${c_ok}"
	fi
	if grep -q '^MAKEFLAGS="-j\$(nproc)"' /etc/makepkg.conf 2>/dev/null; then
		local mk_extra=""
		grep -q "^PKGEXT='\.pkg\.tar'" /etc/makepkg.conf 2>/dev/null && mk_extra=" + PKGEXT=.pkg.tar"
		printf " %b makepkg optimisé : MAKEFLAGS=\"-j\$(nproc)\"%s\n" "${c_ok}" "${mk_extra}"
	fi
	if [ -f /etc/systemd/system.conf.d/10-archx-fast-shutdown.conf ]; then
		printf " %b Extinction rapide systemd : DefaultTimeoutStopSec=10s actif\n" "${c_ok}"
	fi
	if ! systemctl is-enabled --quiet NetworkManager-wait-online.service 2>/dev/null; then
		printf " %b Boot réseau rapide : NetworkManager-wait-online désactivé\n" "${c_ok}"
	fi
	if [ -x /usr/local/bin/archx-clean ] && [ -f /etc/systemd/system/paccache.service.d/10-archx-keep2.conf ]; then
		printf " %b Maintenance cache Pacman/AUR : paccache -rk2/-ruk0 & archx-clean prêts\n" "${c_ok}"
	fi

	# 7. GPU NVIDIA + Podman CDI + Toolbox/Distrobox
	if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=name,driver_version --format=csv,noheader >/dev/null 2>&1; then
		local nv_info
		nv_info=$(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>/dev/null | head -n 1)
		printf " %b GPU NVIDIA : %s\n" "${c_ok}" "${nv_info}"
		if systemctl is-active --quiet nvidia-powerd.service 2>/dev/null; then
			printf " %b NVIDIA Dynamic Boost (nvidia-powerd) : actif\n" "${c_ok}"
		else
			printf " %b NVIDIA Dynamic Boost (nvidia-powerd) : inactif\n" "${c_info}"
		fi
	else
		printf " %b nvidia-smi indisponible ou GPU NVIDIA non actif\n" "${c_warn}"
	fi
	if grep -q '^ELECTRON_OZONE_PLATFORM_HINT=auto' /etc/environment 2>/dev/null; then
		printf " %b Wayland Electron natif : ELECTRON_OZONE_PLATFORM_HINT=auto actif\n" "${c_ok}"
	fi
	if grep -q '^NVD_BACKEND=direct' /etc/environment 2>/dev/null; then
		printf " %b Décodage vidéo VA-API NVIDIA : NVD_BACKEND=direct actif\n" "${c_ok}"
	fi
	if [ -f /etc/cdi/nvidia.yaml ]; then
		printf " %b Podman NVIDIA CDI : /etc/cdi/nvidia.yaml présent\n" "${c_ok}"
	else
		printf " %b Podman NVIDIA CDI : /etc/cdi/nvidia.yaml absent\n" "${c_warn}"
	fi
	if command -v podman >/dev/null 2>&1 && command -v distrobox >/dev/null 2>&1 && command -v toolbox >/dev/null 2>&1; then
		printf " %b Conteneurs : podman + toolbox + distrobox prêts\n" "${c_ok}"
	else
		printf " %b Conteneurs : podman/toolbox/distrobox incomplets\n" "${c_info}"
	fi

	# 8. Virtualization (virbr0, libvirtd, Cockpit, VMware)
	if ip link show virbr0 &>/dev/null; then
		local vfs_str=""
		if command -v virtiofsd >/dev/null 2>&1 || [ -x /usr/lib/virtiofsd ]; then
			vfs_str=" + virtiofsd"
		fi
		printf " %b Libvirt Bridge NAT : virbr0 actif%s\n" "${c_ok}" "${vfs_str}"
	else
		printf " %b Libvirt Bridge NAT : virbr0 inactif\n" "${c_warn}"
	fi
	if [ -d /var/lib/libvirt/images ] && [ "$(stat -f -c '%T' /var/lib/libvirt/images 2>/dev/null || true)" = "btrfs" ]; then
		if lsattr -d /var/lib/libvirt/images 2>/dev/null | awk '{print $1}' | grep -q 'C'; then
			printf " %b Btrfs VM Images (/var/lib/libvirt/images) : NoCOW (+C) actif\n" "${c_ok}"
		else
			printf " %b Btrfs VM Images (/var/lib/libvirt/images) : CoW actif (chattr +C recommandé)\n" "${c_info}"
		fi
	fi
	if systemctl is-active --quiet cockpit.socket 2>/dev/null; then
		printf " %b Cockpit Web UI : actif (https://localhost:9090)\n" "${c_ok}"
	else
		printf " %b Cockpit Web UI : inactif\n" "${c_info}"
	fi
	if systemctl is-active --quiet vmware-networks.service 2>/dev/null; then
		printf " %b VMware Workstation : vmware-networks actif\n" "${c_ok}"
	fi

	# 9. TUXEDO TCC & Firewall UFW
	if systemctl is-active --quiet tccd.service 2>/dev/null; then
		local tcc_prof tcc_kb tcc_cp="absent"
		tcc_prof=$(grep -o '"chargingProfile":[[:space:]]*"[^"]*"' /etc/tcc/settings 2>/dev/null | head -n 1)
		tcc_kb=$(grep -o '"keyboardBacklightControlEnabled":[[:space:]]*[a-z]*' /etc/tcc/settings 2>/dev/null | head -n 1)
		grep -qi '"name":[[:space:]]*"Custom[-_]Perf"' /etc/tcc/profiles 2>/dev/null && tcc_cp="Custom-Perf OK"
		printf " %b TUXEDO tccd actif (%s | %s | %s)\n" "${c_ok}" "${tcc_prof:-?}" "${tcc_kb:-?}" "${tcc_cp}"
	else
		printf " %b TUXEDO tccd non actif (normal sur machine non-TUXEDO)\n" "${c_info}"
	fi
	if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
		printf " %b Pare-feu UFW : actif\n" "${c_ok}"
	else
		printf " %b Pare-feu UFW : inactif ou non installé\n" "${c_warn}"
	fi

	# 10. Flatpaks, DKMS, Microcode, TRIM, Snapper & rEFInd Hooks
	if command -v flatpak >/dev/null 2>&1; then
		local fp_count
		fp_count=$(flatpak list --app --columns=application 2>/dev/null | wc -l)
		printf " %b Flatpak : %s application(s) installée(s)\n" "${c_info}" "${fp_count}"
	fi
	if command -v dkms >/dev/null 2>&1; then
		local dkms_out dkms_broken
		dkms_out=$(dkms status 2>/dev/null || true)
		if [ -n "${dkms_out}" ]; then
			dkms_broken=$(echo "${dkms_out}" | grep -vi 'installed' || true)
			if [ -z "${dkms_broken}" ]; then
				printf " %b Modules DKMS : tous compilés et installés\n" "${c_ok}"
			else
				printf " %b Modules DKMS en erreur / non compilés :\n%s\n" "${c_warn}" "${dkms_broken}"
			fi
		fi
	fi
	if [ -r /sys/devices/system/cpu/cpu0/microcode/version ]; then
		local ucode_ver
		ucode_ver=$(cat /sys/devices/system/cpu/cpu0/microcode/version 2>/dev/null || true)
		printf " %b Microcode CPU actif : %s\n" "${c_ok}" "${ucode_ver:-?}"
	fi
	if systemctl is-enabled --quiet fstrim.timer 2>/dev/null; then
		printf " %b SSD/NVMe TRIM (fstrim.timer) : activé\n" "${c_ok}"
	else
		printf " %b SSD/NVMe TRIM (fstrim.timer) : inactif\n" "${c_warn}"
	fi
	if [ -f /etc/snapper/configs/root ]; then
		printf " %b Btrfs Snapper : configuré pour /\n" "${c_info}"
	fi
	if command -v sbctl >/dev/null 2>&1; then
		local sb_state
		sb_state=$(sbctl status 2>/dev/null | grep -i "Secure Boot:" | head -n 1 | awk '{$1=$2=""; sub(/^ +/, ""); print}')
		printf " %b Secure Boot (sbctl) : %s\n" "${c_info}" "${sb_state:-installé}"
	fi
	if command -v eac-status >/dev/null 2>&1; then
		printf " %b CachyOS EAC v2 : outil eac-status disponible\n" "${c_info}"
	fi
	if [ -f /etc/pipewire/pipewire.conf.d/10-archx-audio.conf ]; then
		printf " %b Audio PipeWire : horloge multi-fréquences (44.1-96 kHz, min-quantum=256) active\n" "${c_ok}"
	fi
	if [ -f /etc/wireplumber/wireplumber.conf.d/51-archx-bluez-hq.conf ]; then
		printf " %b Audio Bluetooth HD (LDAC hq) : configuré\n" "${c_ok}"
	fi
	local ai_user
	ai_user=$(awk -F: '$3 >= 1000 && $3 < 60000 && $1 != "nobody" {print $1; exit}' /etc/passwd)
	if [ -n "${ai_user}" ] && [ -f "/home/${ai_user}/.config/chrome-flags.conf" ] && grep -q -- '--ozone-platform-hint=auto' "/home/${ai_user}/.config/chrome-flags.conf" 2>/dev/null; then
		printf " %b Navigateurs Chromium Wayland : chrome-flags.conf & vivaldi-flags.conf actifs\n" "${c_ok}"
	fi
	if [ -n "${ai_user}" ] && [ -f "/home/${ai_user}/.config/containers/systemd/ollama.container" ]; then
		printf " %b Lab IA Locale (Podman Quadlets) : Ollama + Open WebUI configurés pour %s\n" "${c_ok}" "${ai_user}"
	fi
	local pacnew_list pacnew_count
	pacnew_list=$(find /etc -maxdepth 4 \( -name '*.pacnew' -o -name '*.pacsave' \) 2>/dev/null || true)
	if [ -n "${pacnew_list}" ]; then
		pacnew_count=$(echo "${pacnew_list}" | wc -l)
		printf " %b Fichiers .pacnew/.pacsave en attente dans /etc (%s) — vérifiez avec 'sudo pacdiff' :\n" "${c_warn}" "${pacnew_count}"
		echo "${pacnew_list}" | head -n 8 | sed 's/^/        • /'
	else
		printf " %b Fichiers .pacnew/.pacsave dans /etc : aucun en attente\n" "${c_ok}"
	fi
	if [ -f /etc/pacman.d/hooks/95-archx-refind-icons.hook ]; then
		printf " %b Hooks Pacman rEFInd : icône os_arch.png & upgrade EFI actifs\n" "${c_ok}"
	fi
	if [ -f /boot/EFI/BOOT/BOOTX64.EFI ]; then
		printf " %b Fallback UEFI : /boot/EFI/BOOT/BOOTX64.EFI présent\n" "${c_ok}"
	else
		printf " %b Fallback UEFI : /boot/EFI/BOOT/BOOTX64.EFI absent\n" "${c_info}"
	fi
	if command -v efibootmgr >/dev/null 2>&1 && [ -d /sys/firmware/efi/efivars ]; then
		local efi_cur efi_ord efi_first
		efi_cur=$(efibootmgr 2>/dev/null | sed -nE 's/^BootCurrent:[[:space:]]*([0-9A-Fa-f]{4}).*/\1/p' | head -n 1)
		efi_ord=$(efibootmgr 2>/dev/null | sed -nE 's/^BootOrder:[[:space:]]*([0-9A-Fa-f,]+).*/\1/p' | head -n 1)
		efi_first="${efi_ord%%,*}"
		if [ -n "${efi_cur}" ] && [ "${efi_cur,,}" = "${efi_first,,}" ]; then
			printf " %b UEFI NVRAM : BootCurrent=%s en tête de BootOrder (%s)\n" "${c_ok}" "${efi_cur}" "${efi_ord}"
		elif [ -n "${efi_cur}" ]; then
			printf " %b UEFI NVRAM : BootCurrent=%s (BootOrder=%s)\n" "${c_info}" "${efi_cur}" "${efi_ord:-?}"
		fi
	fi

	echo "=============================================================================="
}
