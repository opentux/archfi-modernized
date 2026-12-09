#!/bin/bash
# ==============================================================================
# archx — Full-Auto TUXEDO Stellaris Profile Engine (GNOME, Plasma 6, Cinnamon Wayland, COSMIC)
# Reuses lib/common.sh, lib/disk.sh & lib/bootloaders.sh (Zero duplication)
# ==============================================================================

launch_stellaris_profile(){
	STELLARIS_DE="${1:-plasma}"
	case "${STELLARIS_DE}" in
		"gnome")    de_label="GNOME (Wayland)" ;;
		"cinnamon") de_label="Cinnamon (Wayland)" ;;
		"cosmic")   de_label="COSMIC (Wayland)" ;;
		*)          STELLARIS_DE="plasma"; de_label="KDE Plasma 6 (Wayland)" ;;
	esac

	target_hostname="stellaris"
	target_user=""
	target_user_pass=""
	target_root_pass=""
	target_user_nopasswd="1"
	target_autologin="0"
	target_unlock_keyring="0"
	target_bootloader="refind"
	install_log="/tmp/archx-stellaris-${STELLARIS_DE}-install.log"

	local nextitem="."
	while true; do
		local options=()
		options+=("${txtdiskpartmenu}" "GPT / UEFI (Samsung 990 Pro)")
		options+=("${txtselectpartsmenu}" "Formater, monter & lancer l'install FULL AUTO (${de_label})")
		options+=("${txtunmount}" "")

		local sel
		sel=$(dialog --backtitle "${apptitle}" --title "TUXEDO Stellaris Full Auto — ${de_label}" \
			--cancel-button "${txtback}" --default-item "${nextitem}" \
			--menu "1. Partitionnez votre disque (GPT/UEFI)\n2. Sélectionnez/formatez/montez vos partitions\n3. L'installation complète (${de_label} + CachyOS + RTX 5090 + Gaming + KVM/Podman) démarre sans question !" 0 0 0 \
			"${options[@]}" 3>&1 1>&2 2>&3)
		if [ "$?" != "0" ]; then
			break
		fi
		case "${sel}" in
			"${txtdiskpartmenu}")
				diskpartmenu
				nextitem="${txtselectpartsmenu}"
			;;
			"${txtselectpartsmenu}")
				selectparts "stellaris_after_mount"
				nextitem="${txtunmount}"
			;;
			"${txtunmount}")
				unmountdevices
				nextitem="${txtdiskpartmenu}"
			;;
		esac
	done
}

stellaris_after_mount(){
	if stellaris_collect_inputs; then
		stellaris_run_full_auto
	fi
}

stellaris_select_preset(){
	if [ -n "${ARCHX_PRESET_FILE:-}" ] && [ -f "${ARCHX_PRESET_FILE}" ]; then
		echo "${ARCHX_PRESET_FILE}"
		return 0
	fi

	local found=() seen_real="|" candidate rpath
	shopt -s nullglob
	local candidates=(
		"${scriptdir}/archx-preset.conf"
		"/root/archx-preset.conf"
		"/run/archiso/bootmnt/archx-preset.conf"
		"${scriptdir}/presets/"*.conf
		"/root/presets/"*.conf
		"/run/archiso/bootmnt/presets/"*.conf
		/run/media/*/*/archx-preset.conf
		/run/media/*/*/presets/*.conf
		/mnt/ventoy/archx-preset.conf
		/mnt/ventoy/presets/*.conf
	)
	shopt -u nullglob

	for candidate in "${candidates[@]}"; do
		if [ -f "${candidate}" ]; then
			rpath=$(readlink -f "${candidate}" 2>/dev/null || echo "${candidate}")
			if [[ "${seen_real}" != *"|${rpath}|"* ]]; then
				seen_real+="${rpath}|"
				found+=("${candidate}")
			fi
		fi
	done

	if [ "${#found[@]}" -eq 0 ]; then
		return 1
	elif [ "${#found[@]}" -eq 1 ]; then
		if dialog --backtitle "${apptitle}" --title "Preset TUXEDO détecté" \
			--yesno "Un fichier de présélection a été détecté :\n${found[0]}\n\nVoulez-vous charger ses valeurs par défaut ?" 0 0; then
			echo "${found[0]}"
			return 0
		fi
		return 1
	else
		local p_opts=()
		for candidate in "${found[@]}"; do
			local p_hn p_usr p_bl p_label
			p_hn=$(grep -m1 '^PRESET_HOSTNAME=' "${candidate}" 2>/dev/null | cut -d= -f2- | tr -d '"' | tr -d "'")
			p_usr=$(grep -m1 '^PRESET_USER=' "${candidate}" 2>/dev/null | cut -d= -f2- | tr -d '"' | tr -d "'")
			p_bl=$(grep -m1 '^PRESET_BOOTLOADER=' "${candidate}" 2>/dev/null | cut -d= -f2- | tr -d '"' | tr -d "'")
			p_label="$(basename "${candidate}") (${p_hn:-?} | ${p_usr:-?} | ${p_bl:-refind})"
			p_opts+=("${candidate}" "${p_label}")
		done
		p_opts+=("__NONE__" "Saisie manuelle (ne charger aucun preset)")
		local chosen
		chosen=$(dialog --backtitle "${apptitle}" --title "Sélection du Preset Machine" \
			--menu "Plusieurs profils preset ont été détectés — choisissez la machine cible :" 0 0 0 \
			"${p_opts[@]}" 3>&1 1>&2 2>&3)
		if [ "$?" = "0" ] && [ -n "${chosen}" ] && [ "${chosen}" != "__NONE__" ]; then
			echo "${chosen}"
			return 0
		fi
		return 1
	fi
}

stellaris_collect_inputs(){
	local def_hostname="stellaris"
	local def_user=""
	local def_nopasswd="1"
	local def_autologin="0"
	local def_unlock_keyring="0"
	local def_bootloader="refind"
	local preset_skip="0"
	local preset_user_pass=""
	local preset_root_pass=""
	local preset_file=""

	if preset_file=$(stellaris_select_preset); then
		local PRESET_HOSTNAME="" PRESET_USER="" PRESET_USER_NOPASSWD="" PRESET_AUTOLOGIN="" PRESET_UNLOCK_KEYRING="" PRESET_BOOTLOADER=""
		local PRESET_SKIP_PROMPTS="0" PRESET_USER_PASS="" PRESET_ROOT_PASS=""
		# shellcheck disable=SC1090
		source "${preset_file}" 2>/dev/null || true
		[ -n "${PRESET_HOSTNAME}" ] && def_hostname="${PRESET_HOSTNAME}"
		[ -n "${PRESET_USER}" ] && def_user="${PRESET_USER}"
		[ -n "${PRESET_USER_NOPASSWD}" ] && def_nopasswd="${PRESET_USER_NOPASSWD}"
		[ -n "${PRESET_AUTOLOGIN}" ] && def_autologin="${PRESET_AUTOLOGIN}"
		[ -n "${PRESET_UNLOCK_KEYRING}" ] && def_unlock_keyring="${PRESET_UNLOCK_KEYRING}"
		[ -n "${PRESET_BOOTLOADER}" ] && def_bootloader="${PRESET_BOOTLOADER}"
		[ -n "${PRESET_SKIP_PROMPTS}" ] && preset_skip="${PRESET_SKIP_PROMPTS}"
		[ -n "${PRESET_USER_PASS}" ] && preset_user_pass="${PRESET_USER_PASS}"
		[ -n "${PRESET_ROOT_PASS}" ] && preset_root_pass="${PRESET_ROOT_PASS}"
	fi

	if [ "${preset_skip}" = "1" ] && [ -n "${def_hostname}" ] && [[ "${def_user}" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
		target_hostname="${def_hostname}"
		target_user="${def_user}"
		target_user_nopasswd="${def_nopasswd}"
		target_autologin="${def_autologin}"
		target_unlock_keyring="${def_unlock_keyring}"
		target_bootloader="${def_bootloader}"
	else
		target_hostname=$(dialog --backtitle "${apptitle}" --title "Nom de la machine (Hostname)" \
			--inputbox "Entrez le nom de votre PC :" 0 0 "${def_hostname}" 3>&1 1>&2 2>&3)
		[ "$?" != "0" ] || [ -z "${target_hostname}" ] && target_hostname="${def_hostname}"

		while true; do
			target_user=$(dialog --backtitle "${apptitle}" --title "Création du compte utilisateur" \
				--inputbox "Entrez le nom d'utilisateur principal (minuscules, ex: opentux) :" 0 0 "${def_user}" 3>&1 1>&2 2>&3)
			[ "$?" != "0" ] && return 1
			if [[ "${target_user}" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
				break
			else
				dialog --backtitle "${apptitle}" --title "Erreur" \
					--msgbox "Nom d'utilisateur invalide. Utilisez uniquement des minuscules, chiffres, '-' ou '_'." 0 0
			fi
		done
	fi

	if [ -n "${preset_user_pass}" ]; then
		target_user_pass="${preset_user_pass}"
		target_root_pass="${preset_root_pass:-${preset_user_pass}}"
	else
		while true; do
			local p1 p2
			p1=$(dialog --backtitle "${apptitle}" --title "Mot de passe utilisateur (${target_user})" \
				--insecure --passwordbox "Entrez le mot de passe pour ${target_user} :" 0 0 3>&1 1>&2 2>&3)
			[ "$?" != "0" ] && return 1
			p2=$(dialog --backtitle "${apptitle}" --title "Confirmation du mot de passe" \
				--insecure --passwordbox "Confirmez le mot de passe pour ${target_user} :" 0 0 3>&1 1>&2 2>&3)
			[ "$?" != "0" ] && return 1
			if [ -n "${p1}" ] && [ "${p1}" = "${p2}" ]; then
				target_user_pass="${p1}"
				break
			else
				dialog --backtitle "${apptitle}" --title "Erreur" --msgbox "Les mots de passe ne correspondent pas ou sont vides." 0 0
			fi
		done

		if [ "${preset_skip}" = "1" ]; then
			target_root_pass="${target_user_pass}"
		elif dialog --backtitle "${apptitle}" --title "Mot de passe Root" \
			--yesno "Utiliser le même mot de passe pour le compte root ?\n\n(Choisissez 'Non' pour définir un mot de passe root différent)" 0 0; then
			target_root_pass="${target_user_pass}"
		else
			while true; do
				local r1 r2
				r1=$(dialog --backtitle "${apptitle}" --title "Mot de passe Root" \
					--insecure --passwordbox "Entrez le mot de passe pour root :" 0 0 3>&1 1>&2 2>&3)
				[ "$?" != "0" ] && return 1
				r2=$(dialog --backtitle "${apptitle}" --title "Confirmation Root" \
					--insecure --passwordbox "Confirmez le mot de passe pour root :" 0 0 3>&1 1>&2 2>&3)
				[ "$?" != "0" ] && return 1
				if [ -n "${r1}" ] && [ "${r1}" = "${r2}" ]; then
					target_root_pass="${r1}"
					break
				else
					dialog --backtitle "${apptitle}" --title "Erreur" --msgbox "Les mots de passe root ne correspondent pas ou sont vides." 0 0
				fi
			done
		fi
	fi

	if [ "${preset_skip}" != "1" ]; then
		local nopasswd_flag=""
		[ "${def_nopasswd}" = "0" ] && nopasswd_flag="--defaultno"
		if dialog --backtitle "${apptitle}" --title "Privilèges Sudo" ${nopasswd_flag} \
			--yesno "Activer sudo sans mot de passe (NOPASSWD) pour ${target_user} ?\n\n(Recommandé : Oui pour une installation fluide de yay, TUXEDO et AUR)" 0 0; then
			target_user_nopasswd="1"
		else
			target_user_nopasswd="0"
		fi

		local autologin_flag="--defaultno"
		[ "${def_autologin}" = "1" ] && autologin_flag=""
		if dialog --backtitle "${apptitle}" --title "Connexion Automatique (Auto-login)" ${autologin_flag} \
			--yesno "Valider automatiquement la session utilisateur par défaut (${target_user} / ${de_label}) au démarrage sans mot de passe ?" 0 0; then
			target_autologin="1"
			local kr_flag="--defaultno"
			[ "${def_unlock_keyring}" = "1" ] && kr_flag=""
			if dialog --backtitle "${apptitle}" --title "Trousseau sans popup (Auto-login)" ${kr_flag} \
				--yesno "En mode auto-login, initialiser un trousseau par défaut non verrouillé pour éviter la popup « Déverrouillez le trousseau de connexion » au lancement de Chrome/Vivaldi/Bitwarden ?" 0 0; then
				target_unlock_keyring="1"
			else
				target_unlock_keyring="0"
			fi
		else
			target_autologin="0"
			target_unlock_keyring="0"
		fi

		local bl_options=()
		bl_options+=("refind" "rEFInd EFI (Thème OLED custom + hooks auto + multi-OS)")
		bl_options+=("grub" "GRUB EFI (os-prober Dual-Boot + grub-btrfs si snapshots)")
		bl_options+=("limine" "Limine EFI (Bootloader moderne CachyOS + snapshots)")
		bl_options+=("systemd-boot" "systemd-boot EFI (Léger & rapide)")
		target_bootloader=$(dialog --backtitle "${apptitle}" --title "Chargeur d'amorçage UEFI (Bootloader)" \
			--default-item "${def_bootloader}" --menu "Choisissez le bootloader UEFI à installer automatiquement :" 0 0 0 \
			"${bl_options[@]}" 3>&1 1>&2 2>&3)
		[ "$?" != "0" ] || [ -z "${target_bootloader}" ] && target_bootloader="${def_bootloader}"
	else
		dialog --backtitle "${apptitle}" --title "Confirmation Preset (${de_label})" \
			--yesno "Preset chargé ($(basename "${preset_file}")) :\n\n• Hostname   : ${target_hostname}\n• Utilisateur: ${target_user} (NOPASSWD=${target_user_nopasswd})\n• Auto-login : ${target_autologin} (Trousseau libre=${target_unlock_keyring})\n• Bootloader : ${target_bootloader}\n\nLancer l'installation complète maintenant ?" 0 0 || return 1
	fi
	return 0
}

configure_stellaris_session_and_autologin(){
	local de="${1}"
	local user="${2}"
	local autologin="${3:-0}"
	local unlock_keyring="${4:-0}"

	case "${de}" in
		"gnome"|"cinnamon")
			local gdm_session="gnome"
			[ "${de}" = "cinnamon" ] && gdm_session="cinnamon-wayland"
			mkdir -p /mnt/var/lib/AccountsService/users /mnt/etc/gdm
			cat << EOF > "/mnt/var/lib/AccountsService/users/${user}"
[User]
Session=${gdm_session}
SystemAccount=false
EOF
			if [ "${autologin}" = "1" ]; then
				echo "Activation de la connexion automatique GDM (${user} -> ${gdm_session})..."
				cat << EOF > /mnt/etc/gdm/custom.conf
[daemon]
WaylandEnable=true
AutomaticLoginEnable=True
AutomaticLogin=${user}
EOF
			else
				cat << 'EOF' > /mnt/etc/gdm/custom.conf
[daemon]
WaylandEnable=true
EOF
			fi
		;;
		"plasma")
			mkdir -p /mnt/etc/sddm.conf.d
			if [ "${autologin}" = "1" ]; then
				echo "Activation de la connexion automatique SDDM (${user} -> plasma)..."
				cat << EOF > /mnt/etc/sddm.conf.d/10-archx-autologin.conf
[Autologin]
User=${user}
Session=plasma
Relogin=false
EOF
			fi
		;;
		"cosmic")
			if [ "${autologin}" = "1" ]; then
				echo "Activation de la connexion automatique cosmic-greeter (${user} -> start-cosmic)..."
				mkdir -p /mnt/etc/greetd
				local gconf="/mnt/etc/greetd/cosmic-greeter.toml"
				if [ ! -f "${gconf}" ]; then
					cat << 'EOF' > "${gconf}"
[terminal]
vt = 1

[default_session]
command = "cosmic-comp cosmic-greeter"
user = "cosmic-greeter"
EOF
				fi
				if ! grep -q '^\[initial_session\]' "${gconf}" 2>/dev/null; then
					cat << EOF >> "${gconf}"

[initial_session]
command = "start-cosmic"
user = "${user}"
EOF
				fi
			fi
		;;
	esac

	# Optional passwordless default keyring strictly when auto-login + unlock_keyring are both enabled
	if [ "${autologin}" = "1" ] && [ "${unlock_keyring}" = "1" ]; then
		echo "Configuration du trousseau sans popup pour le mode Auto-login (${user})..."
		if [ "${de}" = "plasma" ]; then
			mkdir -p "/mnt/home/${user}/.config"
			cat << 'EOF' > "/mnt/home/${user}/.config/kwalletrc"
[Wallet]
Enabled=false
First Use=false
EOF
			arch-chroot /mnt chown -R "${user}:${user}" "/home/${user}/.config/kwalletrc" 2>/dev/null || true
		else
			mkdir -p "/mnt/home/${user}/.local/share/keyrings"
			echo -n "Default_keyring" > "/mnt/home/${user}/.local/share/keyrings/default"
			cat << 'EOF' > "/mnt/home/${user}/.local/share/keyrings/Default_keyring.keyring"
[keyring]
display-name=Default keyring
ctime=0
mtime=0
lock-on-idle=false
lock-after=false
EOF
			chmod 700 "/mnt/home/${user}/.local/share/keyrings"
			chmod 600 "/mnt/home/${user}/.local/share/keyrings/default" "/mnt/home/${user}/.local/share/keyrings/Default_keyring.keyring"
			arch-chroot /mnt chown -R "${user}:${user}" "/home/${user}/.local" 2>/dev/null || true
		fi
	fi
}

_stellaris_steps(){
	# Auto-detect CPU microcode & GPU stack (Intel / AMD / NVIDIA)
	local cpu_vendor ucode_pkg="intel-ucode"
	cpu_vendor=$(grep -m1 "vendor_id" /proc/cpuinfo 2>/dev/null | awk '{print $3}')
	if [ "${cpu_vendor}" = "AuthenticAMD" ]; then
		ucode_pkg="amd-ucode"
	elif [ "${cpu_vendor}" != "GenuineIntel" ]; then
		ucode_pkg="intel-ucode amd-ucode"
	fi

	local gpu_pci has_intel_gpu=0 has_amd_gpu=0 has_nvidia_gpu=0 gpu_summary=""
	gpu_pci=$(lspci 2>/dev/null | grep -iE 'VGA|3D|Display' || true)
	echo "${gpu_pci}" | grep -iq 'Intel' && has_intel_gpu=1
	echo "${gpu_pci}" | grep -iqE 'AMD|ATI|Radeon' && has_amd_gpu=1
	echo "${gpu_pci}" | grep -iq 'NVIDIA' && has_nvidia_gpu=1
	# Fallback if lspci unavailable: keep classic Intel + NVIDIA Stellaris profile
	if [ "${has_intel_gpu}" = "0" ] && [ "${has_amd_gpu}" = "0" ] && [ "${has_nvidia_gpu}" = "0" ]; then
		has_intel_gpu=1
		has_nvidia_gpu=1
	fi
	[ "${has_intel_gpu}" = "1" ] && gpu_summary+="Intel iGPU "
	[ "${has_amd_gpu}" = "1" ] && gpu_summary+="AMD Radeon "
	[ "${has_nvidia_gpu}" = "1" ] && gpu_summary+="NVIDIA Open + CUDA + PRIME"

	echo "=============================================================================="
	echo " ARCHX FULL AUTO UEFI — TUXEDO Stellaris (${de_label})"
	echo "=============================================================================="
	echo " - Machine      : ${target_hostname} | Utilisateur : ${target_user} (Auto-login : ${target_autologin})"
	echo " - Locale / Kbd : fr_FR.UTF-8 / AZERTY fr / Europe/Paris (UTC)"
	echo " - Noyau / CPU  : linux-cachyos + headers + dkms + ${ucode_pkg}"
	echo " - GPU détecté  : ${gpu_summary}"
	echo " - Virtu / Lab  : QEMU/KVM + libvirt + virt-manager + swtpm + Podman + NVIDIA CDI"
	if [ "${STELLARIS_DE}" = "gnome" ] || [ "${STELLARIS_DE}" = "cinnamon" ]; then
		echo "                  + gnome-boxes (${de_label})"
	fi
	echo " - Réseau / UFW : NetworkManager (iwd + dnsmasq cache) + WIRELESS_REGDOM=FR + UFW"
	echo " - Gaming / GUI : Pack Gaming CachyOS + Wine/Proton CachyOS + Cache Shaders Illimité"
	echo " - Bootloader   : ${target_bootloader} (UEFI) + Plymouth spinner + mkinitcpio LZ4"
	echo "=============================================================================="

	# [1/15] Reflector
	echo ">>> [1/15] Optimisation des miroirs Pacman avec Reflector (Germany, France - 15 miroirs)..."
	pacman -S --needed --noconfirm reflector 2>/dev/null || true
	command -v reflector >/dev/null 2>&1 && reflector --country Germany,France --latest 15 --protocol https --sort rate --save /etc/pacman.d/mirrorlist || true

	# [2/15] Pacman & CachyOS Repos
	echo ">>> [2/15] Configuration Pacman & Dépôts CachyOS..."
	optimize_pacman "/etc/pacman.conf"
	enable_cachyos_repos 0

	# [3/15] Pacstrap Base + CachyOS Kernel
	echo ">>> [3/15] Installation du système de base et du noyau CachyOS (pacstrap)..."
	local mirrorlist_pkg="cachyos-v3-mirrorlist"
	[ "${cachy_arch}" = "v4" ] && mirrorlist_pkg="cachyos-v4-mirrorlist"

	local base_pkgs="base base-devel linux-cachyos linux-cachyos-headers dkms linux-firmware ${ucode_pkg}"
	base_pkgs+=" cachyos-keyring cachyos-mirrorlist ${mirrorlist_pkg} cachyos-settings"
	base_pkgs+=" zram-generator plymouth lz4 btrfs-progs dosfstools xfsprogs f2fs-tools efibootmgr grub os-prober refind"
	base_pkgs+=" networkmanager iwd wireless-regdb sudo git wget curl nano vim bash-completion pacman-contrib reflector pciutils usbutils"

	pacstrap /mnt ${base_pkgs} || { echo "ERREUR CRITIQUE : pacstrap a échoué."; return 1; }
	propagate_cachyos_repos_to_mnt
	optimize_makepkg "/mnt"

	# [4/15] fstab & crypttab
	echo ">>> [4/15] Génération de /etc/fstab (UUID)..."
	genfstab -U -p /mnt > /mnt/etc/fstab
	[ "${luksdrive:-0}" = "1" ] && [ -n "${crypttab}" ] && echo -e "${crypttab}" >> /mnt/etc/crypttab

	# [5/15] Hostname, Europe/Paris, UTC & NTP
	echo ">>> [5/15] Hostname (${target_hostname}), Europe/Paris & horloge UTC..."
	echo "${target_hostname}" > /mnt/etc/hostname
	cat << EOF > /mnt/etc/hosts
127.0.0.1   localhost
::1         localhost
127.0.1.1   ${target_hostname}.localdomain ${target_hostname}
EOF
	ln -sf /usr/share/zoneinfo/Europe/Paris /mnt/etc/localtime
	arch-chroot /mnt hwclock --systohc --utc
	arch-chroot /mnt systemctl enable systemd-timesyncd.service 2>/dev/null || true

	# [6/15] French Locale, AZERTY & DE Theme
	echo ">>> [6/15] Français intégral (fr_FR.UTF-8), clavier AZERTY (fr) et thème sombre..."
	apply_keyboard_and_locale "/mnt" "fr" "fr_FR.UTF-8"

	mkdir -p /mnt/etc/skel/.config/gtk-3.0 /mnt/etc/skel/.config/gtk-4.0
	if [ "${STELLARIS_DE}" = "gnome" ]; then
		cat << 'EOF' > /mnt/etc/dconf/db/local.d/01-theme-extensions
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
gtk-theme='adw-gtk3-dark'
show-battery-percentage=true

[org/gnome/shell]
disable-user-extensions=false
enabled-extensions=['appindicatorsupport@rgcjonas.gmail.com', 'dash-to-dock@micxgx.gmail.com']
favorite-apps=['org.gnome.Nautilus.desktop', 'google-chrome.desktop', 'cachyos-pi.desktop', 'org.gnome.Console.desktop', 'org.gnome.TextEditor.desktop', 'net.nokyan.Resources.desktop', 'org.gnome.Boxes.desktop', 'virt-manager.desktop']

[org/gnome/shell/extensions/dash-to-dock]
multi-monitor=true
dock-position='BOTTOM'
dock-fixed=false
autohide=true
intellihide=true
height-fraction=0.9
extend-height=false
dash-max-icon-size=48
icon-size-fixed=false
show-apps-at-top=true
show-trash=true
apply-custom-theme=false
transparency-mode='DYNAMIC'
background-opacity=0.8
disable-overview-on-startup=true

[org/gnome/TextEditor]
style-scheme='cobalt'
show-line-numbers=true
highlight-current-line=true
show-map=true
spellcheck=true
show-right-margin=false

[org/gnome/desktop/wm/preferences]
button-layout='appmenu:minimize,maximize,close'
action-double-click-titlebar='toggle-maximize'
action-middle-click-titlebar='none'
action-right-click-titlebar='menu'

[org/gnome/mutter]
center-new-windows=true
attach-modal-dialogs=true

[org/gnome/desktop/screensaver]
lock-enabled=false
lock-delay=uint32 0

[org/gnome/desktop/session]
idle-delay=uint32 0

[org/gnome/desktop/sound]
event-sounds=false
input-feedback-sounds=false

[org/gnome/settings-daemon/plugins/power]
idle-dim=false
sleep-inactive-ac-type='nothing'
sleep-inactive-battery-type='suspend'
sleep-inactive-battery-timeout=900

[org/gnome/desktop/peripherals/touchpad]
tap-to-click=true
two-finger-scrolling-enabled=true
edge-scrolling-enabled=false
natural-scroll=false

[org/gnome/desktop/search-providers]
disable-external=true

[org/gnome/desktop/notifications]
show-banners=true
show-in-lock-screen=false

[org/gnome/software]
download-updates=false
download-updates-notify=false
allow-updates=true
EOF
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-3.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-application-prefer-dark-theme=1
EOF
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-4.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-application-prefer-dark-theme=1
EOF
	elif [ "${STELLARIS_DE}" = "cinnamon" ]; then
		cat << 'EOF' > /mnt/etc/dconf/db/local.d/01-theme-extensions
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
gtk-theme='adw-gtk3-dark'
icon-theme='Papirus-Dark'

[org/cinnamon/desktop/interface]
gtk-theme='adw-gtk3-dark'
icon-theme='Papirus-Dark'

[org/cinnamon/theme]
name='cinnamon'

[org/cinnamon/desktop/wm/preferences]
theme='adw-gtk3-dark'

[org/cinnamon/desktop/sound]
event-sounds=false

[org/cinnamon/desktop/peripherals/touchpad]
tap-to-click=true
two-finger-scrolling-enabled=true
edge-scrolling-enabled=false
natural-scroll=false

[org/cinnamon/settings-daemon/plugins/power]
sleep-inactive-ac-type='nothing'
sleep-inactive-battery-type='suspend'
sleep-inactive-battery-timeout=900

[org/cinnamon/desktop/screensaver]
lock-enabled=false

[org/gnome/TextEditor]
style-scheme='cobalt'
show-line-numbers=true
highlight-current-line=true
show-map=true
spellcheck=true
show-right-margin=false

[org/gnome/software]
download-updates=false
download-updates-notify=false
allow-updates=true
EOF
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-3.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-4.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF
	elif [ "${STELLARIS_DE}" = "cosmic" ]; then
		mkdir -p /mnt/etc/skel/.config/cosmic/com.system76.CosmicTheme.Mode/v1 \
		         /mnt/etc/skel/.config/cosmic/com.system76.CosmicComp/v1
		echo "true" > /mnt/etc/skel/.config/cosmic/com.system76.CosmicTheme.Mode/v1/is_dark
		cat << 'EOF' > /mnt/etc/skel/.config/cosmic/com.system76.CosmicComp/v1/xkb_config
(
    rules: "",
    model: "",
    layout: "fr",
    variant: "",
    options: None,
)
EOF
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-3.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-4.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF
	else
		cat << 'EOF' > /mnt/etc/xdg/kdeglobals
[General]
ColorScheme=BreezeDark

[KDE]
LookAndFeelPackage=org.kde.breezedark.desktop
EOF
		cp -f /mnt/etc/xdg/kdeglobals /mnt/etc/skel/.config/kdeglobals
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-3.0/settings.ini
[Settings]
gtk-theme-name=Breeze-Dark
gtk-application-prefer-dark-theme=1
EOF
		cat << 'EOF' > /mnt/etc/skel/.config/gtk-4.0/settings.ini
[Settings]
gtk-theme-name=Breeze-Dark
gtk-application-prefer-dark-theme=1
EOF
	fi

	# [7/15] Root & User + Sudoers + Fastfetch
	echo ">>> [7/15] Comptes root & ${target_user}, sudoers et fastfetch..."
	echo "root:${target_root_pass}" | arch-chroot /mnt chpasswd
	arch-chroot /mnt id "${target_user}" &>/dev/null || \
		arch-chroot /mnt useradd -m -G wheel,lp,sys,network,power,video,audio,storage,input -s /bin/bash "${target_user}"
	echo "${target_user}:${target_user_pass}" | arch-chroot /mnt chpasswd

	mkdir -p /mnt/etc/sudoers.d
	sed -i 's/^# %wheel ALL=(ALL:ALL) ALL/%wheel ALL=(ALL:ALL) ALL/' /mnt/etc/sudoers
	if [ "${target_user_nopasswd}" = "1" ]; then
		echo "${target_user} ALL=(ALL:ALL) NOPASSWD: ALL" > "/mnt/etc/sudoers.d/${target_user}"
		chmod 440 "/mnt/etc/sudoers.d/${target_user}"
	else
		echo "${target_user} ALL=(ALL:ALL) NOPASSWD: ALL" > "/mnt/etc/sudoers.d/99-archx-temp"
		chmod 440 "/mnt/etc/sudoers.d/99-archx-temp"
	fi

	configure_fastfetch_bashrc "/mnt"
	mkdir -p "/mnt/home/${target_user}/.config/gtk-3.0" "/mnt/home/${target_user}/.config/gtk-4.0"
	cp -f /mnt/etc/skel/.config/gtk-3.0/settings.ini "/mnt/home/${target_user}/.config/gtk-3.0/settings.ini"
	cp -f /mnt/etc/skel/.config/gtk-4.0/settings.ini "/mnt/home/${target_user}/.config/gtk-4.0/settings.ini"
	if [ "${STELLARIS_DE}" = "plasma" ]; then
		cp -f /mnt/etc/xdg/kxkbrc "/mnt/home/${target_user}/.config/kxkbrc"
		cp -f /mnt/etc/xdg/plasma-localerc "/mnt/home/${target_user}/.config/plasma-localerc"
		cp -f /mnt/etc/xdg/kdeglobals "/mnt/home/${target_user}/.config/kdeglobals"
	elif [ "${STELLARIS_DE}" = "cosmic" ] && [ -d /mnt/etc/skel/.config/cosmic ]; then
		cp -rf /mnt/etc/skel/.config/cosmic "/mnt/home/${target_user}/.config/"
	fi
	arch-chroot /mnt chown -R "${target_user}:${target_user}" "/home/${target_user}"

	# [8/15] Auto-detected GPU Drivers (Intel / AMD / NVIDIA Open + CUDA + PRIME)
	echo ">>> [8/15] Pilotes GPU détectés (${gpu_summary})..."
	if [ "${has_intel_gpu}" = "1" ]; then
		arch-chroot /mnt pacman -S --needed --noconfirm \
			mesa lib32-mesa intel-media-driver libva-intel-driver libva-utils vdpauinfo \
			vulkan-intel lib32-vulkan-intel intel-compute-runtime vpl-gpu-rt
	fi
	if [ "${has_amd_gpu}" = "1" ]; then
		arch-chroot /mnt pacman -S --needed --noconfirm \
			mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon libva-utils vdpauinfo
	fi
	if [ "${has_nvidia_gpu}" = "1" ]; then
		if ! arch-chroot /mnt pacman -S --needed --noconfirm linux-cachyos-nvidia-open 2>/dev/null; then
			arch-chroot /mnt pacman -S --needed --noconfirm nvidia-open-dkms
		fi
		arch-chroot /mnt pacman -S --needed --noconfirm \
			nvidia-utils lib32-nvidia-utils nvidia-settings nvidia-prime \
			libva-nvidia-driver opencl-nvidia cuda

		mkdir -p /mnt/etc/modprobe.d
		cat << 'EOF' > /mnt/etc/modprobe.d/nvidia.conf
options nvidia_drm modeset=1 fbdev=1
options nvidia NVreg_PreserveVideoMemoryAllocations=1 NVreg_TemporaryFilePath=/var/tmp NVreg_EnableAggressiveVblank=1
EOF
		arch-chroot /mnt systemctl enable nvidia-suspend.service nvidia-hibernate.service nvidia-resume.service nvidia-powerd.service 2>/dev/null || true
	fi

	# [9/15] PipeWire + Codecs + Fonts
	echo ">>> [9/15] Audio PipeWire, codecs multimédia et polices complètes..."
	arch-chroot /mnt pacman -S --needed --noconfirm \
		pipewire pipewire-audio pipewire-pulse pipewire-alsa pipewire-jack \
		lib32-pipewire wireplumber pavucontrol \
		ffmpeg gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad \
		gst-plugins-ugly gst-libav gst-plugin-pipewire gst-plugin-va \
		libdvdcss x264 x265 aom dav1d svt-av1 lame flac opus vorbis-tools \
		ttf-dejavu ttf-liberation noto-fonts noto-fonts-cjk noto-fonts-emoji \
		noto-fonts-extra ttf-ubuntu-font-family ttf-fira-code ttf-jetbrains-mono \
		ttf-roboto adwaita-fonts cantarell-fonts gnu-free-fonts

	# [10/15] Desktop Environment (vital core decoupled from extra apps for Arch rolling resilience)
	if [ "${STELLARIS_DE}" = "gnome" ]; then
		echo ">>> [10/15] GNOME complet, AppIndicator, Dash to Dock, Extension Manager, Flatpaks & apps..."
		arch-chroot /mnt pacman -S --needed --noconfirm \
			gnome-shell gnome-session gnome-control-center gnome-settings-daemon \
			nautilus gnome-terminal gnome-console gnome-tweaks gnome-text-editor \
			loupe papers file-roller gnome-calculator gnome-system-monitor \
			gnome-disk-utility gnome-keyring gnome-backgrounds nm-connection-editor \
			gdm gnome-software flatpak xdg-desktop-portal xdg-desktop-portal-gnome xdg-desktop-portal-gtk \
			gnome-shell-extension-appindicator adw-gtk-theme

		arch-chroot /mnt pacman -S --needed --noconfirm extension-manager gnome-shell-extension-dash-to-dock 2>/dev/null || true
		arch-chroot /mnt systemctl enable gdm.service 2>/dev/null || true
		arch-chroot /mnt flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true

		echo "Installation Flatpak : Ressources, Bottles, Flatseal, Flatsweep, SSH Pilot, DistroShelf, BoxBuddy, Dissent, LocalSend & adw-gtk3-dark..."
		local gnome_flatpaks=(
			net.nokyan.Resources
			com.usebottles.Bottles
			com.github.tchx84.Flatseal
			io.github.giantpinkrobots.flatsweep
			io.github.mfat.sshpilot
			com.ranfdev.DistroShelf
			io.github.dvlv.boxbuddyrs
			so.libdb.dissent
			org.localsend.localsend_app
			org.gtk.Gtk3theme.adw-gtk3-dark
		)
		if ! arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${gnome_flatpaks[@]}" 2>/dev/null; then
			for fp_app in "${gnome_flatpaks[@]}"; do
				arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${fp_app}" 2>/dev/null || true
			done
		fi

		# First-boot service to pull matching Flatpak NVIDIA/VAAPI GPU runtimes once the real GPU driver is active
		mkdir -p /mnt/etc/systemd/system
		cat << 'EOF' > /mnt/etc/systemd/system/archx-flatpak-gpu.service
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
		arch-chroot /mnt systemctl enable archx-flatpak-gpu.service 2>/dev/null || true

		mkdir -p /mnt/etc/dconf/db/gdm.d "/mnt/home/${target_user}/.config/autostart" /mnt/usr/local/bin
		cat << 'EOF' > /mnt/etc/dconf/db/gdm.d/00-keyboard
[org/gnome/desktop/input-sources]
sources=[('xkb', 'fr')]
EOF
		cat << 'EOF' > /mnt/usr/local/bin/archx-gnome-firstlogin
#!/bin/bash
gsettings set org.gnome.shell disable-user-extensions false
gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark'
gsettings set org.gnome.desktop.interface show-battery-percentage true
gnome-extensions enable appindicatorsupport@rgcjonas.gmail.com 2>/dev/null || true
gnome-extensions enable dash-to-dock@micxgx.gmail.com 2>/dev/null || true
PI_DESKTOP=$(pacman -Qlq cachyos-packageinstaller 2>/dev/null | grep -E '^/usr/share/applications/[^/]+\.desktop$' | head -n 1 | xargs -r basename)
[ -z "${PI_DESKTOP}" ] && PI_DESKTOP="cachyos-pi.desktop"
gsettings set org.gnome.shell favorite-apps "['org.gnome.Nautilus.desktop', 'google-chrome.desktop', '${PI_DESKTOP}', 'org.gnome.Console.desktop', 'org.gnome.TextEditor.desktop', 'net.nokyan.Resources.desktop', 'org.gnome.Boxes.desktop', 'virt-manager.desktop']"

# Dash to Dock settings (using dconf write to bypass local extension schema lookup)
dconf write /org/gnome/shell/extensions/dash-to-dock/multi-monitor true
dconf write /org/gnome/shell/extensions/dash-to-dock/dock-position "'BOTTOM'"
dconf write /org/gnome/shell/extensions/dash-to-dock/dock-fixed false
dconf write /org/gnome/shell/extensions/dash-to-dock/autohide true
dconf write /org/gnome/shell/extensions/dash-to-dock/intellihide true
dconf write /org/gnome/shell/extensions/dash-to-dock/height-fraction 0.9
dconf write /org/gnome/shell/extensions/dash-to-dock/extend-height false
dconf write /org/gnome/shell/extensions/dash-to-dock/dash-max-icon-size 48
dconf write /org/gnome/shell/extensions/dash-to-dock/icon-size-fixed false
dconf write /org/gnome/shell/extensions/dash-to-dock/show-apps-at-top true
dconf write /org/gnome/shell/extensions/dash-to-dock/show-trash true
dconf write /org/gnome/shell/extensions/dash-to-dock/apply-custom-theme false
dconf write /org/gnome/shell/extensions/dash-to-dock/transparency-mode "'DYNAMIC'"
dconf write /org/gnome/shell/extensions/dash-to-dock/background-opacity 0.8
dconf write /org/gnome/shell/extensions/dash-to-dock/disable-overview-on-startup true

# GNOME Text Editor (Cobalt + line numbers + highlight current line + minimap)
gsettings set org.gnome.TextEditor style-scheme 'cobalt'
gsettings set org.gnome.TextEditor show-line-numbers true
gsettings set org.gnome.TextEditor highlight-current-line true
gsettings set org.gnome.TextEditor show-map true
gsettings set org.gnome.TextEditor spellcheck true
gsettings set org.gnome.TextEditor show-right-margin false

gsettings set org.gnome.desktop.wm.preferences button-layout 'appmenu:minimize,maximize,close'
gsettings set org.gnome.desktop.wm.preferences action-double-click-titlebar 'toggle-maximize'
gsettings set org.gnome.desktop.wm.preferences action-middle-click-titlebar 'none'
gsettings set org.gnome.desktop.wm.preferences action-right-click-titlebar 'menu'
gsettings set org.gnome.mutter center-new-windows true
gsettings set org.gnome.mutter attach-modal-dialogs true
gsettings set org.gnome.desktop.screensaver lock-enabled false
gsettings set org.gnome.desktop.screensaver lock-delay 0
gsettings set org.gnome.desktop.session idle-delay 0
gsettings set org.gnome.desktop.sound event-sounds false
gsettings set org.gnome.desktop.sound input-feedback-sounds false
gsettings set org.gnome.settings-daemon.plugins.power idle-dim false
gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type 'nothing'
gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-type 'suspend'
gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-battery-timeout 900
gsettings set org.gnome.desktop.peripherals.touchpad tap-to-click true
gsettings set org.gnome.desktop.peripherals.touchpad two-finger-scrolling-enabled true
gsettings set org.gnome.desktop.peripherals.touchpad edge-scrolling-enabled false
gsettings set org.gnome.desktop.peripherals.touchpad natural-scroll false
gsettings set org.gnome.desktop.search-providers disable-external true
gsettings set org.gnome.desktop.notifications show-banners true
gsettings set org.gnome.desktop.notifications show-in-lock-screen false
gsettings set org.gnome.software download-updates false
gsettings set org.gnome.software download-updates-notify false
gsettings set org.gnome.software allow-updates true
rm -f "$HOME/.config/autostart/archx-gnome-setup.desktop"
EOF
		chmod 755 /mnt/usr/local/bin/archx-gnome-firstlogin
		cat << 'EOF' > "/mnt/home/${target_user}/.config/autostart/archx-gnome-setup.desktop"
[Desktop Entry]
Type=Application
Name=archx GNOME Setup
Exec=/usr/local/bin/archx-gnome-firstlogin
Hidden=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
		arch-chroot /mnt chown -R "${target_user}:${target_user}" "/home/${target_user}/.config/autostart"
		configure_stellaris_session_and_autologin "gnome" "${target_user}" "${target_autologin}" "${target_unlock_keyring}"
		arch-chroot /mnt dconf update 2>/dev/null || true
	elif [ "${STELLARIS_DE}" = "cinnamon" ]; then
		echo ">>> [10/15] Cinnamon 100% Wayland (socle GTK/GNOME), thèmes sombres, Flatpaks & apps..."
		arch-chroot /mnt pacman -S --needed --noconfirm \
			cinnamon cinnamon-translations nemo nemo-fileroller nemo-image-converter nemo-share \
			xed xreader xviewer xviewer-plugins xorg-xwayland \
			gnome-terminal gnome-console gnome-text-editor gnome-calculator gnome-disk-utility \
			gnome-keyring gnome-backgrounds file-roller nm-connection-editor blueman \
			adw-gtk-theme papirus-icon-theme gdm gnome-software flatpak \
			xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-xapp

		arch-chroot /mnt systemctl enable gdm.service 2>/dev/null || true
		# Enforce Wayland-only Cinnamon: hide legacy X11 session & persist via Pacman hook
		if [ -f /mnt/usr/share/xsessions/cinnamon.desktop ]; then
			grep -q '^Hidden=true' /mnt/usr/share/xsessions/cinnamon.desktop || echo "Hidden=true" >> /mnt/usr/share/xsessions/cinnamon.desktop
		fi
		mkdir -p /mnt/etc/pacman.d/hooks
		cat << 'EOF' > /mnt/etc/pacman.d/hooks/97-archx-cinnamon-wayland-only.hook
[Trigger]
Operation=Install
Operation=Upgrade
Type=Package
Target=cinnamon

[Action]
Description=Enforcing Cinnamon Wayland-only mode (hiding legacy X11 session)...
When=PostTransaction
Exec=/bin/sh -c 'if [ -f /usr/share/xsessions/cinnamon.desktop ] && ! grep -q "^Hidden=true" /usr/share/xsessions/cinnamon.desktop; then echo "Hidden=true" >> /usr/share/xsessions/cinnamon.desktop; fi'
EOF

		arch-chroot /mnt flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
		echo "Installation Flatpak (socle GTK) : Ressources, Bottles, Flatseal, Flatsweep, SSH Pilot, DistroShelf, BoxBuddy, Dissent, LocalSend & adw-gtk3-dark..."
		local cinnamon_flatpaks=(
			net.nokyan.Resources
			com.usebottles.Bottles
			com.github.tchx84.Flatseal
			io.github.giantpinkrobots.flatsweep
			io.github.mfat.sshpilot
			com.ranfdev.DistroShelf
			io.github.dvlv.boxbuddyrs
			so.libdb.dissent
			org.localsend.localsend_app
			org.gtk.Gtk3theme.adw-gtk3-dark
		)
		if ! arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${cinnamon_flatpaks[@]}" 2>/dev/null; then
			for fp_app in "${cinnamon_flatpaks[@]}"; do
				arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${fp_app}" 2>/dev/null || true
			done
		fi

		mkdir -p /mnt/etc/systemd/system
		cat << 'EOF' > /mnt/etc/systemd/system/archx-flatpak-gpu.service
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
		arch-chroot /mnt systemctl enable archx-flatpak-gpu.service 2>/dev/null || true

		mkdir -p /mnt/etc/dconf/db/gdm.d "/mnt/home/${target_user}/.config/autostart" /mnt/usr/local/bin
		cat << 'EOF' > /mnt/etc/dconf/db/gdm.d/00-keyboard
[org/gnome/desktop/input-sources]
sources=[('xkb', 'fr')]
EOF
		cat << 'EOF' > /mnt/usr/local/bin/archx-cinnamon-firstlogin
#!/bin/bash
gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' 2>/dev/null || true
gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark' 2>/dev/null || true
gsettings set org.gnome.desktop.interface icon-theme 'Papirus-Dark' 2>/dev/null || true
gsettings set org.cinnamon.desktop.interface gtk-theme 'adw-gtk3-dark' 2>/dev/null || true
gsettings set org.cinnamon.desktop.interface icon-theme 'Papirus-Dark' 2>/dev/null || true
gsettings set org.cinnamon.desktop.wm.preferences theme 'adw-gtk3-dark' 2>/dev/null || true
gsettings set org.cinnamon.desktop.sound event-sounds false 2>/dev/null || true
gsettings set org.cinnamon.desktop.peripherals.touchpad tap-to-click true 2>/dev/null || true
gsettings set org.cinnamon.desktop.peripherals.touchpad two-finger-scrolling-enabled true 2>/dev/null || true
gsettings set org.cinnamon.desktop.peripherals.touchpad edge-scrolling-enabled false 2>/dev/null || true
gsettings set org.cinnamon.desktop.peripherals.touchpad natural-scroll false 2>/dev/null || true
gsettings set org.cinnamon.settings-daemon.plugins.power sleep-inactive-ac-type 'nothing' 2>/dev/null || true
gsettings set org.cinnamon.settings-daemon.plugins.power sleep-inactive-battery-type 'suspend' 2>/dev/null || true
gsettings set org.cinnamon.settings-daemon.plugins.power sleep-inactive-battery-timeout 900 2>/dev/null || true
gsettings set org.cinnamon.desktop.screensaver lock-enabled false 2>/dev/null || true
gsettings set org.gnome.TextEditor style-scheme 'cobalt' 2>/dev/null || true
gsettings set org.gnome.TextEditor show-line-numbers true 2>/dev/null || true
gsettings set org.gnome.TextEditor highlight-current-line true 2>/dev/null || true
gsettings set org.gnome.TextEditor show-map true 2>/dev/null || true
gsettings set org.gnome.TextEditor spellcheck true 2>/dev/null || true
gsettings set org.gnome.TextEditor show-right-margin false 2>/dev/null || true
gsettings set org.gnome.software download-updates false 2>/dev/null || true
gsettings set org.gnome.software download-updates-notify false 2>/dev/null || true
gsettings set org.gnome.software allow-updates true 2>/dev/null || true
rm -f "$HOME/.config/autostart/archx-cinnamon-setup.desktop"
EOF
		chmod 755 /mnt/usr/local/bin/archx-cinnamon-firstlogin
		cat << 'EOF' > "/mnt/home/${target_user}/.config/autostart/archx-cinnamon-setup.desktop"
[Desktop Entry]
Type=Application
Name=archx Cinnamon Wayland Setup
Exec=/usr/local/bin/archx-cinnamon-firstlogin
Hidden=false
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
		arch-chroot /mnt chown -R "${target_user}:${target_user}" "/home/${target_user}/.config/autostart"
		configure_stellaris_session_and_autologin "cinnamon" "${target_user}" "${target_autologin}" "${target_unlock_keyring}"
		arch-chroot /mnt dconf update 2>/dev/null || true
	elif [ "${STELLARIS_DE}" = "cosmic" ]; then
		echo ">>> [10/15] COSMIC Desktop 100% Wayland (socle Plasma), thème sombre, Flatpaks & apps..."
		arch-chroot /mnt pacman -S --needed --noconfirm \
			cosmic-app-library cosmic-applets cosmic-bg cosmic-comp cosmic-files \
			cosmic-greeter cosmic-idle cosmic-launcher cosmic-monitor cosmic-notifications \
			cosmic-osd cosmic-osk cosmic-panel cosmic-player cosmic-randr cosmic-screenshot \
			cosmic-session cosmic-settings cosmic-settings-daemon cosmic-sound-theme \
			cosmic-store cosmic-terminal cosmic-text-editor cosmic-theme-bundles \
			cosmic-viewer cosmic-wallpapers cosmic-workspaces xdg-desktop-portal-cosmic \
			xdg-desktop-portal-gtk gnome-keyring adw-gtk-theme papirus-icon-theme \
			flatpak file-roller nm-connection-editor

		arch-chroot /mnt systemctl enable cosmic-greeter.service cosmic-greeter-daemon.service 2>/dev/null || true
		arch-chroot /mnt flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
		echo "Installation Flatpak (socle Plasma) : Bottles, Flatseal, Flatsweep, SSH Pilot, DistroShelf, BoxBuddy, Dissent & LocalSend..."
		local cosmic_flatpaks=(
			com.usebottles.Bottles
			com.github.tchx84.Flatseal
			io.github.giantpinkrobots.flatsweep
			io.github.mfat.sshpilot
			com.ranfdev.DistroShelf
			io.github.dvlv.boxbuddyrs
			so.libdb.dissent
			org.localsend.localsend_app
		)
		if ! arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${cosmic_flatpaks[@]}" 2>/dev/null; then
			for fp_app in "${cosmic_flatpaks[@]}"; do
				arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${fp_app}" 2>/dev/null || true
			done
		fi
		mkdir -p /mnt/etc/systemd/system
		cat << 'EOF' > /mnt/etc/systemd/system/archx-flatpak-gpu.service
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
		arch-chroot /mnt systemctl enable archx-flatpak-gpu.service 2>/dev/null || true
		configure_stellaris_session_and_autologin "cosmic" "${target_user}" "${target_autologin}" "${target_unlock_keyring}"
		arch-chroot /mnt dconf update 2>/dev/null || true
	else
		echo ">>> [10/15] KDE Plasma 6 complet (BreezeDark), packs FR & apps..."
		arch-chroot /mnt pacman -S --needed --noconfirm \
			plasma-desktop plasma-workspace konsole dolphin ark spectacle \
			plasma-nm plasma-pa powerdevil kscreen breeze breeze-gtk \
			kde-gtk-config kwalletmanager kwallet-pam kate okular gwenview \
			kalk filelight partitionmanager bluedevil print-manager \
			sddm sddm-kcm flatpak discover flatpak-kcm \
			xdg-desktop-portal xdg-desktop-portal-kde xdg-desktop-portal-gtk

		arch-chroot /mnt systemctl enable sddm.service 2>/dev/null || true
		arch-chroot /mnt flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
		echo "Installation Flatpak : Bottles, Flatseal, Flatsweep, SSH Pilot, DistroShelf, BoxBuddy, Dissent & LocalSend..."
		local plasma_flatpaks=(
			com.usebottles.Bottles
			com.github.tchx84.Flatseal
			io.github.giantpinkrobots.flatsweep
			io.github.mfat.sshpilot
			com.ranfdev.DistroShelf
			io.github.dvlv.boxbuddyrs
			so.libdb.dissent
			org.localsend.localsend_app
		)
		if ! arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${plasma_flatpaks[@]}" 2>/dev/null; then
			for fp_app in "${plasma_flatpaks[@]}"; do
				arch-chroot /mnt flatpak install --system --noninteractive -y flathub "${fp_app}" 2>/dev/null || true
			done
		fi
		mkdir -p /mnt/etc/systemd/system
		cat << 'EOF' > /mnt/etc/systemd/system/archx-flatpak-gpu.service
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
		arch-chroot /mnt systemctl enable archx-flatpak-gpu.service 2>/dev/null || true
		if [ -f /mnt/usr/share/sddm/scripts/Xsetup ]; then
			grep -q "setxkbmap" /mnt/usr/share/sddm/scripts/Xsetup || echo "setxkbmap fr 2>/dev/null || true" >> /mnt/usr/share/sddm/scripts/Xsetup
		fi
		configure_stellaris_session_and_autologin "plasma" "${target_user}" "${target_autologin}" "${target_unlock_keyring}"
		arch-chroot /mnt dconf update 2>/dev/null || true
	fi

	# Common user applications installed separately from core DE (resilient per-pkg fallback)
	echo "Installation des applications complémentaires (navigateurs, multimédia, monitoring, archives)..."
	local common_apps=(firefox firefox-i18n-fr hunspell vivaldi vivaldi-ffmpeg-codecs bitwarden vlc mpv btop htop fastfetch nvtop inxi nmon 7zip unrar)
	if ! arch-chroot /mnt pacman -S --needed --noconfirm "${common_apps[@]}" 2>/dev/null; then
		for capp in "${common_apps[@]}"; do
			arch-chroot /mnt pacman -S --needed --noconfirm "${capp}" 2>/dev/null || true
		done
	fi

	# [11/15] Services: NetworkManager (iwd + FR + dnsmasq cache), Bluetooth, CUPS+HPLIP, NVMe/SMART/fwupd, Lab CLI, TRIM, UFW
	echo ">>> [11/15] Services : NetworkManager (iwd + FR + cache DNS dnsmasq), Bluetooth, CUPS+HPLIP, SMART/NVMe/fwupd, Lab CLI, TRIM & UFW..."
	arch-chroot /mnt pacman -S --needed --noconfirm \
		bluez bluez-utils cups cups-pdf hplip system-config-printer avahi nss-mdns \
		smartmontools nvme-cli fwupd wl-clipboard lm_sensors mtr iperf3 ethtool
	configure_wifi_fr_iwd "/mnt"
	configure_dnsmasq_cache "/mnt"
	configure_firewall_ufw "/mnt"
	arch-chroot /mnt systemctl enable NetworkManager.service bluetooth.service cups.service avahi-daemon.service smartd.service fstrim.timer paccache.timer 2>/dev/null || true

	# [12/15] Automatic Virtualization (KVM/swtpm/virt-manager + gnome-boxes on GNOME/Cinnamon) & Podman ONLY + NVIDIA CDI
	echo ">>> [12/15] Virtualisation QEMU/KVM + swtpm + Podman (uniquement) + NVIDIA CDI..."
	local with_boxes=0
	if [ "${STELLARIS_DE}" = "gnome" ] || [ "${STELLARIS_DE}" = "cinnamon" ]; then
		with_boxes=1
	fi
	install_kvm_libvirt_suite "/mnt" "${target_user}" "${with_boxes}"
	install_podman_nvidia_suite "/mnt" "${target_user}"

	# [13/15] yay + TUXEDO + CachyOS GUI Tools + Complete Gaming Stack + Unlimited Shader Cache
	echo ">>> [13/15] yay, TUXEDO Stellaris, Outils GUI CachyOS & Pack Gaming CachyOS Complet..."
	if ! arch-chroot /mnt pacman -S --needed --noconfirm yay 2>/dev/null; then
		arch-chroot /mnt su - "${target_user}" -c "rm -rf /tmp/yay-bin && git clone https://aur.archlinux.org/yay-bin.git /tmp/yay-bin && cd /tmp/yay-bin && makepkg -si --noconfirm && rm -rf /tmp/yay-bin" || true
	fi

	if [ "${STELLARIS_DE}" = "gnome" ]; then
		arch-chroot /mnt pacman -Q extension-manager &>/dev/null || \
			arch-chroot /mnt su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' extension-manager" || true
		arch-chroot /mnt pacman -Q gnome-shell-extension-appindicator &>/dev/null || \
			arch-chroot /mnt su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' gnome-shell-extension-appindicator" || true
		arch-chroot /mnt pacman -Q gnome-shell-extension-dash-to-dock &>/dev/null || \
			arch-chroot /mnt su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' gnome-shell-extension-dash-to-dock" || true
	fi

	# CachyOS package replacements (zlib-ng-compat) + cachy-update + Cockpit + VMware Workstation
	install_cachy_update_and_replacements "/mnt" "${target_user}"
	install_cockpit_suite "/mnt" "${target_user}"
	install_vmware_workstation_suite "/mnt" "${target_user}"

	arch-chroot /mnt pacman -S --needed --noconfirm tuxedo-drivers-dkms tuxedo-control-center-bin 2>/dev/null || \
		arch-chroot /mnt su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' tuxedo-drivers-dkms tuxedo-control-center-bin" || true
	arch-chroot /mnt pacman -S --needed --noconfirm google-chrome 2>/dev/null || \
		arch-chroot /mnt su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' google-chrome" || true

	# Ensure full AppImage/Flatpak/AUR runtime support for CachyOS Package Installer 2.0 (paru is the AUR backend)
	arch-chroot /mnt pacman -S --needed --noconfirm paru fuse2 fuse3 squashfuse 2>/dev/null || true
	for gui_pkg in cachyos-packageinstaller cachyos-kernel-manager cachyos-sysctl-manager cachyos-hello scx-manager scx-scheds scx-tools; do
		arch-chroot /mnt pacman -S --needed --noconfirm "${gui_pkg}" 2>/dev/null || true
	done
	if [ "${STELLARIS_DE}" = "gnome" ]; then
		local pi_desktop=""
		pi_desktop=$(arch-chroot /mnt pacman -Qlq cachyos-packageinstaller 2>/dev/null | grep -E '^/usr/share/applications/[^/]+\.desktop$' | head -n 1 | xargs -r basename)
		if [ -n "${pi_desktop}" ] && [ "${pi_desktop}" != "cachyos-pi.desktop" ]; then
			sed -i "s|'cachyos-pi.desktop'|'${pi_desktop}'|g" /mnt/etc/dconf/db/local.d/01-theme-extensions 2>/dev/null || true
			arch-chroot /mnt dconf update 2>/dev/null || true
		fi
	fi
	for game_meta in cachyos-gaming-meta cachyos-gaming-applications; do
		arch-chroot /mnt pacman -S --needed --noconfirm "${game_meta}" 2>/dev/null || true
	done

	local wine_extra="zenity"
	[ "${STELLARIS_DE}" = "plasma" ] && wine_extra="zenity kdialog"
	arch-chroot /mnt pacman -S --needed --noconfirm wine-cachyos winetricks wine-mono wine-gecko ${wine_extra} 2>/dev/null || \
	arch-chroot /mnt pacman -S --needed --noconfirm wine-staging winetricks wine-mono wine-gecko ${wine_extra} 2>/dev/null || true

	for game_pkg in proton-cachyos-native proton-cachyos-slr umu-launcher steam lutris gamescope gamemode lib32-gamemode mangohud lib32-mangohud goverlay heroic-games-launcher lsfg-vk xpadneo-dkms; do
		arch-chroot /mnt pacman -S --needed --noconfirm "${game_pkg}" 2>/dev/null || \
			arch-chroot /mnt su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' ${game_pkg}" 2>/dev/null || true
	done
	# Optional French spellcheck dictionary (moved from Arch extra to AUR)
	arch-chroot /mnt su - "${target_user}" -c "yay -S --needed --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' hunspell-fr" 2>/dev/null || true

	if [ "${STELLARIS_DE}" = "gnome" ] || [ "${STELLARIS_DE}" = "cinnamon" ]; then
		arch-chroot /mnt pacman -S --needed --noconfirm gtk4 libadwaita json-glib libsoup3 libgee libarchive hicolor-icon-theme desktop-file-utils 2>/dev/null || true
		arch-chroot /mnt pacman -S --noconfirm protonplus 2>/dev/null || \
			arch-chroot /mnt su - "${target_user}" -c "yay -S --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' protonplus" 2>/dev/null || true
		arch-chroot /mnt gtk4-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
		arch-chroot /mnt gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
		arch-chroot /mnt update-desktop-database -q /usr/share/applications 2>/dev/null || true
		arch-chroot /mnt glib-compile-schemas /usr/share/glib-2.0/schemas 2>/dev/null || true
	else
		arch-chroot /mnt pacman -S --needed --noconfirm qt6-base qt6-declarative qt6-wayland python-pyside6 hicolor-icon-theme desktop-file-utils 2>/dev/null || true
		arch-chroot /mnt pacman -S --noconfirm protonup-qt 2>/dev/null || \
			arch-chroot /mnt su - "${target_user}" -c "yay -S --noconfirm --answerdiff None --answerclean None --mflags '--noconfirm' protonup-qt" 2>/dev/null || true
		arch-chroot /mnt gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
		arch-chroot /mnt update-desktop-database -q /usr/share/applications 2>/dev/null || true
	fi

	# Gaming Tweaks + Unlimited NVIDIA Shader Cache
	arch-chroot /mnt gpasswd -a "${target_user}" gamemode 2>/dev/null || true
	arch-chroot /mnt gpasswd -a "${target_user}" realtime 2>/dev/null || true
	mkdir -p /mnt/etc/security/limits.d /mnt/etc/modules-load.d
	cat << 'EOF' > /mnt/etc/security/limits.d/99-gaming.conf
*               hard    nofile          1048576
*               soft    nofile          1048576
*               hard    memlock         unlimited
*               soft    memlock         unlimited
*               hard    nice            -20
*               soft    nice            -20
EOF
	echo "ntsync" > /mnt/etc/modules-load.d/ntsync.conf
	configure_nvidia_unlimited_shader_cache "/mnt"
	configure_gaming_extras "/mnt" "${target_user}"

	# TUXEDO Power Management & Custom TCC Defaults (Reduced capacity, OS backlight, delayed tray)
	for srv in power-profiles-daemon.service tuned.service tuned-ppd.service tlp.service auto-cpufreq.service; do
		arch-chroot /mnt systemctl disable "${srv}" 2>/dev/null || true
		arch-chroot /mnt systemctl mask "${srv}" 2>/dev/null || true
	done
	arch-chroot /mnt systemctl unmask tccd.service tccd-sleep.service 2>/dev/null || true
	arch-chroot /mnt systemctl enable tccd.service tccd-sleep.service 2>/dev/null || true
	configure_tuxedo_tcc_defaults "/mnt" "${target_user}"

	# [14/15] CachyOS System Pack (Ananicy, ADIOS, ZRAM, Plymouth, mkinitcpio LZ4, Sysctl, Snapper if @snapshots)
	echo ">>> [14/15] Pack Système CachyOS (ADIOS, ZRAM, Ananicy-cpp, Plymouth spinner, mkinitcpio LZ4, Sysctl)..."
	arch-chroot /mnt pacman -S --needed --noconfirm ananicy-cpp cachyos-ananicy-rules cachyos-rate-mirrors 2>/dev/null || \
	arch-chroot /mnt pacman -S --needed --noconfirm ananicy-cpp 2>/dev/null || true
	arch-chroot /mnt systemctl enable ananicy-cpp.service 2>/dev/null || true

	if [ "${btrfs_root_subvols:-0}" = "1" ] && [ "${btrfs_has_snapshots:-0}" = "1" ]; then
		arch-chroot /mnt pacman -S --needed --noconfirm snapper snap-pac btrfs-assistant 2>/dev/null || true
		arch-chroot /mnt systemctl enable snapper-timeline.timer snapper-cleanup.timer 2>/dev/null || true
	fi

	apply_adios_ioscheduler "/mnt"
	configure_zram "/mnt"
	configure_journald_limit "/mnt"
	configure_earlyoom "/mnt"
	configure_scx_loader "/mnt"
	optimize_mkinitcpio_plymouth "/mnt" "${has_nvidia_gpu}"
	apply_sysctl_tweaks "/mnt"
	configure_disable_ipv6_sysctl "/mnt"

	# [15/15] UEFI Bootloader (shared lib/bootloaders.sh + curated Kernel 7.3+ Perf/Lab Silent Boot params) & global archx install
	echo ">>> [15/15] Installation du Bootloader UEFI (${target_bootloader}) avec optimisations noyau Perf/Lab..."
	local final_kparams="${ARCHX_PERF_KPARAMS}"
	if [ "${has_nvidia_gpu}" != "1" ]; then
		final_kparams=$(echo "${final_kparams}" | sed -E 's/\b(nvidia\.NVreg_DynamicPowerManagement=0x00|nvidia-drm\.modeset=1|nvidia-drm\.fbdev=1)\b//g; s/  +/ /g; s/^ //; s/ $//')
	fi
	install_bootloader_uefi "${target_bootloader}" "${final_kparams}" "TUXEDO Stellaris — CachyOS (${de_label})"
	install_archx_to_target "/mnt"

	rm -f /mnt/etc/sudoers.d/99-archx-temp 2>/dev/null || true
	return 0
}

stellaris_run_full_auto(){
	clear
	local start_ts
	start_ts=$(date +%s)
	: > "${install_log}"

	_stellaris_steps 2>&1 | tee -a "${install_log}"
	local install_rc="${PIPESTATUS[0]}"

	local end_ts elapsed mins secs
	end_ts=$(date +%s)
	elapsed=$((end_ts - start_ts))
	mins=$((elapsed / 60))
	secs=$((elapsed % 60))

	mkdir -p /mnt/var/log
	cp -f "${install_log}" "/mnt/var/log/archx-stellaris-${STELLARIS_DE}-install.log" 2>/dev/null || true

	local err_count=0
	err_count=$(grep -icE "^(==> )?(ERROR|ERREUR CRITIQUE|erreur :)" "${install_log}" 2>/dev/null) || true
	err_count="${err_count:-0}"

	echo ""
	echo "=============================================================================="
	if [ "${install_rc}" -eq 0 ]; then
		echo " INSTALLATION AUTOMATIQUE TERMINÉE AVEC SUCCÈS ! (${de_label})"
	else
		echo " INSTALLATION INTERROMPUE AVEC ERREUR (code ${install_rc})"
	fi
	echo " - Durée totale      : ${mins} min ${secs} s"
	echo " - Journal complet   : /mnt/var/log/archx-stellaris-${STELLARIS_DE}-install.log"
	echo " - Erreurs détectées : ${err_count}"
	echo "=============================================================================="
	if [ "${err_count}" -gt 0 ]; then
		echo "--- Extrait des erreurs relevées dans le log ---"
		grep -iE "^(==> )?(ERROR|ERREUR CRITIQUE|erreur :)" "${install_log}" | tail -n 10
		echo "------------------------------------------------"
	fi
	pressanykey

	if [ "${install_rc}" -eq 0 ]; then
		if dialog --backtitle "${apptitle}" --title "Installation Terminée (${mins}m ${secs}s)" \
			--yesno "L'installation complète du TUXEDO Stellaris (${de_label}) est terminée !\n\nJournal sauvegardé dans : /var/log/archx-stellaris-${STELLARIS_DE}-install.log\n\nVoulez-vous démonter les partitions et redémarrer maintenant ?" 0 0; then
			clear
			umount -R /mnt 2>/dev/null || true
			swapoff -a 2>/dev/null || true
			reboot
		fi
	fi
}
