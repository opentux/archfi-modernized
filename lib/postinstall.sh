#!/bin/bash
# ==============================================================================
# archx — Unified Post-Installation & Maintenance Module
# Works both on an already installed Arch system and inside /mnt chroot (--post)
# ==============================================================================

install_kernel_headers_and_dkms_local(){
	echo "Détection des noyaux installés et installation des headers + dkms..."
	local k_pkgs="dkms"
	pacman -Q linux &>/dev/null && k_pkgs="${k_pkgs} linux-headers"
	pacman -Q linux-lts &>/dev/null && k_pkgs="${k_pkgs} linux-lts-headers"
	pacman -Q linux-zen &>/dev/null && k_pkgs="${k_pkgs} linux-zen-headers"
	pacman -Q linux-hardened &>/dev/null && k_pkgs="${k_pkgs} linux-hardened-headers"
	pacman -Q linux-cachyos &>/dev/null && k_pkgs="${k_pkgs} linux-cachyos-headers"
	pacman -S --needed --noconfirm ${k_pkgs}
}

configure_nvidia_local(){
	echo "Configuration des pilotes NVIDIA (VA-API, modprobe, services veille & Dynamic Boost)..."
	pacman -S --needed --noconfirm libva-nvidia-driver opencl-nvidia 2>/dev/null || true
	mkdir -p /etc/modprobe.d
	cat << 'EOF' > /etc/modprobe.d/nvidia.conf
options nvidia_drm modeset=1 fbdev=1
options nvidia NVreg_PreserveVideoMemoryAllocations=1 NVreg_TemporaryFilePath=/var/tmp NVreg_EnableAggressiveVblank=1
EOF
	systemctl enable nvidia-suspend.service 2>/dev/null || true
	systemctl enable nvidia-hibernate.service 2>/dev/null || true
	systemctl enable nvidia-resume.service 2>/dev/null || true
	systemctl enable nvidia-powerd.service 2>/dev/null || true

	append_kernel_cmdline "nvidia-drm.modeset=1 nvidia-drm.fbdev=1" ""
	configure_nvidia_unlimited_shader_cache ""

	local mkconf="/etc/mkinitcpio.conf"
	if [ -f "${mkconf}" ] && ! grep -q "nvidia_drm" "${mkconf}"; then
		sed -i 's/^MODULES=(\(.*\))/MODULES=(\1 nvidia nvidia_modeset nvidia_uvm nvidia_drm)/' "${mkconf}"
		sed -i 's/MODULES=( /MODULES=(/' "${mkconf}"
		mkinitcpio -P
	fi
}

post_menu_pacman(){
	if dialog --backtitle "${apptitle}" --title "${txtpacmantitle}" --yesno "${txtpacmandesc}" 0 0; then
		clear
		optimize_pacman "/etc/pacman.conf"
		optimize_makepkg ""
		configure_pacman_maintenance ""
		configure_fast_boot_shutdown ""
		pacman -Sy
		dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txtpacmansuccess}" 0 0
	fi
}

post_menu_user(){
	local uname
	uname=$(dialog --backtitle "${apptitle}" --title "${txtusercreate}" --inputbox "${txtusernameprompt}" 0 0 "" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ] && [ -n "${uname}" ]; then
		clear
		useradd -m -G wheel,lp,sys,network,power,video,audio,storage,input -s /bin/bash "${uname}"
		echo "${txtuserpwdprompt} ${uname}:"
		passwd "${uname}"
		mkdir -p /etc/sudoers.d
		sed -i 's/^# %wheel ALL=(ALL:ALL) ALL/%wheel ALL=(ALL:ALL) ALL/' /etc/sudoers
		if dialog --backtitle "${apptitle}" --title "${txtusercreate}" --yesno "${txtusersudoersnopasswd//%1/${uname}}" 0 0; then
			echo "${uname} ALL=(ALL:ALL) NOPASSWD: ALL" > "/etc/sudoers.d/${uname}"
			chmod 440 "/etc/sudoers.d/${uname}"
		fi
		dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txtusersuccess//%1/${uname}}" 0 0
	fi
}

post_menu_gpu(){
	local detected_gpu
	detected_gpu=$(lspci 2>/dev/null | grep -E "VGA|3D|Display")
	local options=()
	options+=("hybrid-intel-nvidia" "${txtgpuhybridintel}")
	options+=("hybrid-amd-nvidia" "${txtgpuhybridamd}")
	options+=("nvidia-open" "${txtgpunvidiaopen}")
	options+=("nvidia-open-dkms" "${txtgpunvidiadkms}")
	options+=("nvidia-580xx" "${txtgpunvidialegacy}")
	options+=("intel" "${txtgpuintel}")
	options+=("amd" "${txtgpuamd}")
	options+=("vm" "${txtgpuvm}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtgputitle}" \
		--menu "${txtgpudesc}\n\nDétecté :\n${detected_gpu}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		clear
		local nv_open_pkg="nvidia-open"
		if pacman -Q linux-cachyos &>/dev/null && pacman -Si linux-cachyos-nvidia-open &>/dev/null; then
			nv_open_pkg="linux-cachyos-nvidia-open"
		elif pacman -Q linux-zen &>/dev/null || pacman -Q linux-lts &>/dev/null || \
		     pacman -Q linux-hardened &>/dev/null || pacman -Q linux-cachyos &>/dev/null || \
		     ! pacman -Q linux &>/dev/null; then
			nv_open_pkg="nvidia-open-dkms"
			install_kernel_headers_and_dkms_local
		fi

		case "${sel}" in
			"hybrid-intel-nvidia")
				pacman -S --needed --noconfirm \
					mesa lib32-mesa intel-media-driver libva-intel-driver libva-utils vdpauinfo \
					vulkan-intel lib32-vulkan-intel intel-compute-runtime vpl-gpu-rt \
					"${nv_open_pkg}" nvidia-utils lib32-nvidia-utils nvidia-settings nvidia-prime cuda
				configure_nvidia_local
			;;
			"hybrid-amd-nvidia")
				pacman -S --needed --noconfirm \
					mesa lib32-mesa xf86-video-amdgpu libva-utils \
					vulkan-radeon lib32-vulkan-radeon \
					"${nv_open_pkg}" nvidia-utils lib32-nvidia-utils nvidia-settings nvidia-prime cuda
				configure_nvidia_local
			;;
			"nvidia-open")
				pacman -S --needed --noconfirm "${nv_open_pkg}" nvidia-utils lib32-nvidia-utils nvidia-settings
				configure_nvidia_local
			;;
			"nvidia-open-dkms")
				install_kernel_headers_and_dkms_local
				pacman -S --needed --noconfirm nvidia-open-dkms nvidia-utils lib32-nvidia-utils nvidia-settings
				configure_nvidia_local
			;;
			"nvidia-580xx")
				if check_regular_user; then
					install_kernel_headers_and_dkms_local
					install_aur_pkgs_local "${target_user}" nvidia-580xx-dkms nvidia-580xx-utils lib32-nvidia-580xx-utils nvidia-580xx-settings
					configure_nvidia_local
				fi
			;;
			"intel")
				pacman -S --needed --noconfirm mesa lib32-mesa intel-media-driver libva-intel-driver libva-utils vdpauinfo vulkan-intel lib32-vulkan-intel
			;;
			"amd")
				pacman -S --needed --noconfirm mesa lib32-mesa xf86-video-amdgpu libva-utils vulkan-radeon lib32-vulkan-radeon
			;;
			"vm")
				pacman -S --needed --noconfirm virtualbox-guest-utils qemu-guest-agent spice-vdagent
				systemctl enable vboxservice.service 2>/dev/null || true
				systemctl enable qemu-guest-agent.service 2>/dev/null || true
			;;
		esac
		pressanykey
	fi
}

post_menu_audio(){
	if dialog --backtitle "${apptitle}" --title "${txtaudiotitle}" --yesno "${txtaudiodesc}" 0 0; then
		clear
		pacman -S --needed --noconfirm \
			pipewire pipewire-audio pipewire-pulse pipewire-alsa pipewire-jack \
			lib32-pipewire wireplumber pavucontrol \
			ffmpeg gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad \
			gst-plugins-ugly gst-libav gst-plugin-pipewire gst-plugin-va \
			libdvdcss x264 x265 aom dav1d svt-av1 lame flac opus vorbis-tools
		pressanykey
	fi
}

post_menu_de(){
	local options=()
	options+=("plasma" "${txtdeplasma}")
	options+=("gnome" "${txtdegnome}")
	options+=("cinnamon" "${txtdecinnamon}")
	options+=("cosmic" "${txtdecosmic}")
	options+=("xfce" "${txtdexfce}")
	options+=("mate" "${txtdemate}")
	options+=("hyprland" "${txtdehyprland}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtdetitle}" --menu "${txtdedesc}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		clear
		pacman -S --needed --noconfirm networkmanager iwd wireless-regdb
		systemctl enable NetworkManager.service 2>/dev/null || true

		case "${sel}" in
			"plasma")
				pacman -S --needed --noconfirm \
					plasma-desktop plasma-workspace plasma-login-manager plasma-systemmonitor konsole dolphin ark spectacle \
					plasma-nm plasma-pa powerdevil kscreen breeze breeze-gtk kde-gtk-config \
					kwalletmanager kwallet-pam kate okular gwenview kalk filelight partitionmanager \
					bluedevil print-manager xdg-desktop-portal xdg-desktop-portal-kde xdg-desktop-portal-gtk

				mkdir -p /etc/xdg /etc/skel/.config/gtk-3.0 /etc/skel/.config/gtk-4.0
				cat << 'EOF' > /etc/xdg/kdeglobals
[General]
ColorScheme=BreezeDark

[KDE]
LookAndFeelPackage=org.kde.breezedark.desktop
EOF
				cp -f /etc/xdg/kdeglobals /etc/skel/.config/kdeglobals
				cat << 'EOF' > /etc/skel/.config/gtk-3.0/settings.ini
[Settings]
gtk-theme-name=Breeze-Dark
gtk-application-prefer-dark-theme=1
EOF
				cat << 'EOF' > /etc/skel/.config/gtk-4.0/settings.ini
[Settings]
gtk-theme-name=Breeze-Dark
gtk-application-prefer-dark-theme=1
EOF
				for u_home in /home/*; do
					if [ -d "${u_home}" ]; then
						local u_name=$(basename "${u_home}")
						mkdir -p "${u_home}/.config/gtk-3.0" "${u_home}/.config/gtk-4.0"
						cp -f /etc/xdg/kdeglobals "${u_home}/.config/kdeglobals"
						cp -f /etc/skel/.config/gtk-3.0/settings.ini "${u_home}/.config/gtk-3.0/settings.ini"
						cp -f /etc/skel/.config/gtk-4.0/settings.ini "${u_home}/.config/gtk-4.0/settings.ini"
						chown -R "${u_name}:${u_name}" "${u_home}/.config" 2>/dev/null || true
					fi
				done

				systemctl disable sddm.service 2>/dev/null || true
				systemctl enable plasmalogin.service 2>/dev/null || true
			;;
			"gnome")
				pacman -S --needed --noconfirm \
					gnome-shell gnome-session gnome-control-center gnome-settings-daemon \
					nautilus gnome-terminal gnome-console gnome-tweaks gnome-text-editor \
					loupe papers file-roller gnome-calculator gnome-system-monitor \
					gnome-disk-utility gnome-keyring gnome-backgrounds nm-connection-editor \
					adw-gtk-theme gnome-shell-extension-appindicator \
					xdg-desktop-portal xdg-desktop-portal-gnome xdg-desktop-portal-gtk gdm
				pacman -S --needed --noconfirm extension-manager 2>/dev/null || true

				mkdir -p /etc/dconf/profile /etc/dconf/db/local.d /etc/dconf/db/gdm.d \
					/etc/skel/.config/gtk-3.0 /etc/skel/.config/gtk-4.0
				cat << 'EOF' > /etc/dconf/profile/user
user-db:user
system-db:local
EOF
				cat << 'EOF' > /etc/dconf/db/local.d/01-theme-extensions
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
gtk-theme='adw-gtk3-dark'

[org/gnome/shell]
disable-user-extensions=false
enabled-extensions=['appindicatorsupport@rgcjonas.gmail.com']
EOF
				cat << 'EOF' > /etc/skel/.config/gtk-3.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-application-prefer-dark-theme=1
EOF
				cat << 'EOF' > /etc/skel/.config/gtk-4.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-application-prefer-dark-theme=1
EOF
				for u_home in /home/*; do
					if [ -d "${u_home}" ]; then
						local u_name=$(basename "${u_home}")
						mkdir -p "${u_home}/.config/gtk-3.0" "${u_home}/.config/gtk-4.0"
						cp -f /etc/skel/.config/gtk-3.0/settings.ini "${u_home}/.config/gtk-3.0/settings.ini"
						cp -f /etc/skel/.config/gtk-4.0/settings.ini "${u_home}/.config/gtk-4.0/settings.ini"
						chown -R "${u_name}:${u_name}" "${u_home}/.config" 2>/dev/null || true
					fi
				done
				dconf update 2>/dev/null || true
				systemctl enable gdm.service 2>/dev/null || true
			;;
			"xfce")
				pacman -S --needed --noconfirm xfce4 xfce4-goodies lightdm lightdm-gtk-greeter pavucontrol
				systemctl enable lightdm.service 2>/dev/null || true
			;;
			"cinnamon")
				pacman -S --needed --noconfirm \
					cinnamon cinnamon-translations nemo nemo-fileroller nemo-image-converter nemo-share \
					xed xreader xviewer xviewer-plugins xorg-xwayland \
					gnome-terminal gnome-console gnome-text-editor gnome-calculator gnome-disk-utility \
					gnome-keyring gnome-backgrounds file-roller nm-connection-editor blueman \
					adw-gtk-theme papirus-icon-theme gdm \
					xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-xapp
				mkdir -p /etc/gdm /etc/dconf/profile /etc/dconf/db/local.d /etc/skel/.config/gtk-3.0 /etc/skel/.config/gtk-4.0
				cat << 'EOF' > /etc/dconf/profile/user
user-db:user
system-db:local
EOF
				cat << 'EOF' > /etc/gdm/custom.conf
[daemon]
WaylandEnable=true
EOF
				if [ -f /usr/share/xsessions/cinnamon.desktop ]; then
					grep -q '^Hidden=true' /usr/share/xsessions/cinnamon.desktop || echo "Hidden=true" >> /usr/share/xsessions/cinnamon.desktop
				fi
				cat << 'EOF' > /etc/dconf/db/local.d/01-theme-extensions
[org/gnome/desktop/interface]
color-scheme='prefer-dark'
gtk-theme='adw-gtk3-dark'
icon-theme='Papirus-Dark'

[org/cinnamon/desktop/interface]
gtk-theme='adw-gtk3-dark'
icon-theme='Papirus-Dark'
EOF
				cat << 'EOF' > /etc/skel/.config/gtk-3.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF
				cat << 'EOF' > /etc/skel/.config/gtk-4.0/settings.ini
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-application-prefer-dark-theme=1
EOF
				for u_home in /home/*; do
					if [ -d "${u_home}" ]; then
						local u_name=$(basename "${u_home}")
						mkdir -p "${u_home}/.config/gtk-3.0" "${u_home}/.config/gtk-4.0"
						cp -f /etc/skel/.config/gtk-3.0/settings.ini "${u_home}/.config/gtk-3.0/settings.ini"
						cp -f /etc/skel/.config/gtk-4.0/settings.ini "${u_home}/.config/gtk-4.0/settings.ini"
						chown -R "${u_name}:${u_name}" "${u_home}/.config" 2>/dev/null || true
					fi
				done
				dconf update 2>/dev/null || true
				systemctl enable gdm.service 2>/dev/null || true
			;;
			"cosmic")
				pacman -S --needed --noconfirm \
					cosmic-app-library cosmic-applets cosmic-bg cosmic-comp cosmic-files \
					cosmic-greeter cosmic-idle cosmic-launcher cosmic-monitor cosmic-notifications \
					cosmic-osd cosmic-osk cosmic-panel cosmic-player cosmic-randr cosmic-screenshot \
					cosmic-session cosmic-settings cosmic-settings-daemon cosmic-sound-theme \
					cosmic-store cosmic-terminal cosmic-text-editor cosmic-theme-bundles \
					cosmic-viewer cosmic-wallpapers cosmic-workspaces xdg-desktop-portal-cosmic \
					xdg-desktop-portal-gtk gnome-keyring adw-gtk-theme papirus-icon-theme file-roller nm-connection-editor
				mkdir -p /etc/skel/.config/cosmic/com.system76.CosmicTheme.Mode/v1 /etc/skel/.config/cosmic/com.system76.CosmicComp/v1
				echo "true" > /etc/skel/.config/cosmic/com.system76.CosmicTheme.Mode/v1/is_dark
				cat << 'EOF' > /etc/skel/.config/cosmic/com.system76.CosmicComp/v1/xkb_config
(
    rules: "",
    model: "",
    layout: "fr",
    variant: "",
    options: None,
)
EOF
				for u_home in /home/*; do
					if [ -d "${u_home}" ]; then
						local u_name=$(basename "${u_home}")
						mkdir -p "${u_home}/.config"
						cp -rf /etc/skel/.config/cosmic "${u_home}/.config/"
						chown -R "${u_name}:${u_name}" "${u_home}/.config/cosmic" 2>/dev/null || true
					fi
				done
				systemctl enable cosmic-greeter.service cosmic-greeter-daemon.service 2>/dev/null || true
			;;
			"mate")
				pacman -S --needed --noconfirm mate mate-extra lightdm lightdm-gtk-greeter
				systemctl enable lightdm.service 2>/dev/null || true
			;;
			"hyprland")
				pacman -S --needed --noconfirm hyprland waybar kitty rofi dunst xdg-desktop-portal-hyprland polkit-kde-agent
			;;
		esac

		if [ "${lang}" = "fr" ] || grep -qi "^LANG=.*fr" /etc/locale.conf 2>/dev/null; then
			apply_keyboard_and_locale "" "fr" "fr_FR.UTF-8"
		fi
		pressanykey
	fi
}

post_menu_fonts(){
	if dialog --backtitle "${apptitle}" --title "${txtfontstitle}" --yesno "${txtfontsdesc}" 0 0; then
		clear
		pacman -S --needed --noconfirm \
			ttf-dejavu ttf-liberation noto-fonts noto-fonts-cjk noto-fonts-emoji \
			noto-fonts-extra ttf-ubuntu-font-family ttf-fira-code ttf-jetbrains-mono \
			ttf-roboto adwaita-fonts cantarell-fonts gnu-free-fonts fontconfig
		fc-cache -fv
		pressanykey
	fi
}

post_menu_services(){
	local options=()
	options+=("networkmanager" "NetworkManager + Wi-Fi FR (WIRELESS_REGDOM=FR) & backend iwd" on)
	options+=("dnsmasq" "Cache DNS local dnsmasq (NM loopback 127.0.0.1, accélère Steam/Web, safe KVM)" on)
	options+=("bluetooth" "Bluetooth (bluez + bluez-utils)" on)
	options+=("cups" "Impression (CUPS + cups-pdf + HPLIP)" on)
	options+=("fstrim" "SSD/NVMe TRIM périodique (fstrim.timer)" on)
	options+=("zram" "ZRAM Swap en RAM (zram-generator, lz4)" on)
	options+=("paccache" "Nettoyage auto du cache pacman (paccache.timer)" on)
	options+=("journald" "Plafonnement du journal systemd-journald à 200M" on)
	options+=("earlyoom" "Protection anti-freeze RAM/ZRAM (earlyoom, masque systemd-oomd)" on)
	options+=("thermald" "Intel Dynamic Tuning Technology (thermald — PC portables Intel uniquement)" on)
	options+=("easyeffects_bt" "Audio avancé : EasyEffects (anti-bruit micro) + Bluetooth LDAC HQ" on)
	options+=("nvme_health" "Santé NVMe & Firmwares (smartmontools, nvme-cli, fwupd)" on)
	options+=("flatpak" "Flatpak + Flathub + intégration Discover/GNOME Software" on)
	options+=("ufw" "Pare-feu UFW (deny incoming + mDNS/KDE Connect/GSConnect/LocalSend)" on)
	options+=("snapper" "Snapshots Btrfs (snapper + snap-pac + btrfs-assistant)" off)

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtservicestitle}" --checklist "${txtservicesdesc}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		clear
		for srv in ${sel}; do
			local clean_srv=$(echo "${srv}" | sed 's/"//g')
			case "${clean_srv}" in
				"networkmanager")
					pacman -S --needed --noconfirm networkmanager iwd wireless-regdb
					configure_wifi_fr_iwd ""
					systemctl enable NetworkManager.service 2>/dev/null || true
				;;
				"dnsmasq")
					configure_dnsmasq_cache ""
				;;
				"bluetooth")
					pacman -S --needed --noconfirm bluez bluez-utils
					systemctl enable bluetooth.service 2>/dev/null || true
				;;
				"cups")
					pacman -S --needed --noconfirm cups cups-pdf hplip system-config-printer avahi nss-mdns
					systemctl enable cups.service avahi-daemon.service 2>/dev/null || true
				;;
				"fstrim")
					systemctl enable fstrim.timer 2>/dev/null || true
				;;
				"zram")
					configure_zram ""
				;;
				"paccache")
					pacman -S --needed --noconfirm pacman-contrib
					systemctl enable paccache.timer 2>/dev/null || true
				;;
				"journald")
					configure_journald_limit ""
				;;
				"earlyoom")
					configure_earlyoom ""
				;;
				"thermald")
					configure_intel_thermald ""
				;;
				"easyeffects_bt")
					configure_audio_easyeffects_bt ""
				;;
				"nvme_health")
					pacman -S --needed --noconfirm smartmontools nvme-cli fwupd 2>/dev/null || true
					systemctl enable smartd.service 2>/dev/null || true
				;;
				"flatpak")
					pacman -S --needed --noconfirm flatpak
					flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
					pacman -Q plasma-desktop &>/dev/null && pacman -S --needed --noconfirm discover flatpak-kcm 2>/dev/null || true
					pacman -Q gnome-shell &>/dev/null && pacman -S --needed --noconfirm gnome-software 2>/dev/null || true
				;;
				"ufw")
					configure_firewall_ufw ""
				;;
				"snapper")
					configure_snapper_root ""
				;;
			esac
		done
		pressanykey
	fi
}

tuxedo_apply_power_local(){
	for srv in power-profiles-daemon.service tuned.service tuned-ppd.service tlp.service auto-cpufreq.service; do
		systemctl stop "${srv}" 2>/dev/null || true
		systemctl disable "${srv}" 2>/dev/null || true
		systemctl mask "${srv}" 2>/dev/null || true
	done
	systemctl unmask tccd.service tccd-sleep.service 2>/dev/null || true
	systemctl enable tccd.service tccd-sleep.service 2>/dev/null || true
}

post_menu_tuxedo(){
	local options=()
	options+=("full" "${txttuxedofull}")
	options+=("drivers" "${txttuxedodrivers}")
	options+=("tcc" "${txttuxedotcc}")
	options+=("power" "${txttuxedopower}")
	options+=("restore" "${txttuxedorestore}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txttuxedotitle}" --menu "${txttuxedodesc}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		case "${sel}" in
			"full")
				check_regular_user || return 1
				clear
				install_kernel_headers_and_dkms_local
				if ! pacman -S --needed --noconfirm tuxedo-drivers-dkms tuxedo-control-center-bin 2>/dev/null; then
					install_aur_pkgs_local "${target_user}" tuxedo-drivers-dkms tuxedo-control-center-bin
				fi
				tuxedo_apply_power_local
				configure_tuxedo_tcc_defaults "" "${target_user}"
				pressanykey
				dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txttuxedosuccess}" 0 0
			;;
			"drivers")
				check_regular_user || return 1
				clear
				install_kernel_headers_and_dkms_local
				pacman -S --needed --noconfirm tuxedo-drivers-dkms 2>/dev/null || install_aur_pkgs_local "${target_user}" tuxedo-drivers-dkms
				pressanykey
			;;
			"tcc")
				check_regular_user || return 1
				clear
				pacman -S --needed --noconfirm tuxedo-control-center-bin 2>/dev/null || install_aur_pkgs_local "${target_user}" tuxedo-control-center-bin
				configure_tuxedo_tcc_defaults "" "${target_user}"
				pressanykey
			;;
			"power")
				clear
				local tu=""
				check_regular_user 2>/dev/null && tu="${target_user}"
				tuxedo_apply_power_local
				configure_tuxedo_tcc_defaults "" "${tu}"
				pressanykey
				dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txttuxedosuccess}" 0 0
			;;
			"restore")
				clear
				systemctl disable tccd.service tccd-sleep.service 2>/dev/null || true
				systemctl unmask power-profiles-daemon.service tuned.service tuned-ppd.service tlp.service auto-cpufreq.service 2>/dev/null || true
				systemctl enable power-profiles-daemon.service 2>/dev/null || true
				pressanykey
				dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txttuxedorestoresuccess}" 0 0
			;;
		esac
	fi
}

cachyos_install_gaming_local(){
	local install_lsfg=0
	if dialog --backtitle "${apptitle}" --title "${txtlsfgvktitle}" --yesno "${txtlsfgvkdesc}" 0 0; then
		install_lsfg=1
	fi
	clear
	echo "=== Installation Pack Gaming CachyOS Complet, Wine/Proton CachyOS & Cache Shaders Illimité ==="
	for gm in cachyos-gaming-meta cachyos-gaming-applications; do
		pacman -S --needed --noconfirm "${gm}" 2>/dev/null || true
	done
	if ! pacman -S --needed --noconfirm wine-cachyos winetricks wine-mono wine-gecko zenity kdialog 2>/dev/null; then
		pacman -S --needed --noconfirm wine-staging winetricks wine-mono wine-gecko zenity kdialog 2>/dev/null || \
		pacman -S --needed --noconfirm wine winetricks wine-mono wine-gecko zenity kdialog 2>/dev/null || true
	fi
	local game_pkgs="proton-cachyos-native proton-cachyos-slr umu-launcher steam lutris gamescope gamemode lib32-gamemode mangohud lib32-mangohud goverlay heroic-games-launcher xpadneo-dkms"
	[ "${install_lsfg}" = "1" ] && game_pkgs+=" lsfg-vk"
	for gp in ${game_pkgs}; do
		if ! pacman -S --needed --noconfirm "${gp}" 2>/dev/null; then
			if check_regular_user 2>/dev/null; then
				install_aur_pkgs_local "${target_user}" "${gp}" 2>/dev/null || true
			fi
		fi
	done
	# Bottles via official Flathub Flatpak (recommended upstream, avoids AUR Python/GTK conflicts)
	pacman -S --needed --noconfirm flatpak 2>/dev/null || true
	flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
	flatpak install --system --noninteractive -y flathub com.usebottles.Bottles 2>/dev/null || true

	if pacman -Q gnome-shell &>/dev/null || pacman -Q cinnamon &>/dev/null; then
		echo "Bureau GTK (GNOME/Cinnamon) détecté : installation propre de ProtonPlus (GTK4/Libadwaita)..."
		pacman -S --needed --noconfirm gtk4 libadwaita json-glib libsoup3 libgee libarchive hicolor-icon-theme desktop-file-utils 2>/dev/null || true
		pacman -S --noconfirm protonplus 2>/dev/null || true
		gtk4-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
		gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
		update-desktop-database -q /usr/share/applications 2>/dev/null || true
		glib-compile-schemas /usr/share/glib-2.0/schemas 2>/dev/null || true
	else
		echo "Installation propre de ProtonUp-Qt (Qt6)..."
		pacman -S --needed --noconfirm qt6-base qt6-declarative qt6-wayland python-pyside6 hicolor-icon-theme desktop-file-utils 2>/dev/null || true
		pacman -S --noconfirm protonup-qt 2>/dev/null || true
		gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor 2>/dev/null || true
		update-desktop-database -q /usr/share/applications 2>/dev/null || true
	fi

	for u_home in /home/*; do
		if [ -d "${u_home}" ]; then
			local u_name=$(basename "${u_home}")
			gpasswd -a "${u_name}" gamemode 2>/dev/null || true
			gpasswd -a "${u_name}" realtime 2>/dev/null || true
		fi
	done
	mkdir -p /etc/security/limits.d /etc/modules-load.d
	cat << 'EOF' > /etc/security/limits.d/99-gaming.conf
*               hard    nofile          1048576
*               soft    nofile          1048576
*               hard    memlock         unlimited
*               soft    memlock         unlimited
*               hard    nice            -20
*               soft    nice            -20
EOF
	echo "ntsync" > /etc/modules-load.d/ntsync.conf
	configure_nvidia_unlimited_shader_cache ""
	configure_gaming_extras "" ""
}

post_menu_cachyos(){
	local options=()
	options+=("full" "${txtcachyosfull}")
	options+=("repo" "${txtcachyosrepoonly}")
	options+=("kernel" "${txtcachyoskernelonly}")
	options+=("guitools" "${txtcachyosguitoolsonly}")
	options+=("gaming" "${txtcachyosgamingonly}")
	options+=("schedulers" "${txtcachyosscheduleronly}")
	options+=("sysctl" "${txtcachyossysctlonly}")
	options+=("zram" "${txtcachyoszramonly}")
	options+=("ananicy" "${txtcachyosananicyonly}")
	options+=("scx" "${txtcachyosscxonly}")
	options+=("mirrors" "${txtcachyosmirrorsonly}")
	options+=("mkinitcpio" "${txtcachyosmkinitcpioonly}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtcachyostitle}" --menu "${txtcachyosdesc}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		clear
		case "${sel}" in
			"full")
				enable_cachyos_repos 1
				pacman -S --needed --noconfirm linux-cachyos linux-cachyos-headers cachyos-settings
				local tu=""
				check_regular_user 2>/dev/null && tu="${target_user}"
				install_cachy_update_and_replacements "" "${tu}"
				apply_adios_ioscheduler ""
				apply_sysctl_tweaks ""
				configure_zram ""
				configure_dnsmasq_cache ""
				configure_journald_limit ""
				configure_earlyoom ""
				configure_scx_loader ""
				pacman -S --needed --noconfirm ananicy-cpp cachyos-ananicy-rules 2>/dev/null || pacman -S --needed --noconfirm ananicy-cpp 2>/dev/null || true
				systemctl enable ananicy-cpp.service 2>/dev/null || true
				optimize_mkinitcpio_plymouth "" 0
				pressanykey
				dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txtcachyossuccess}" 0 0
			;;
			"repo") enable_cachyos_repos 1; pressanykey ;;
			"kernel") enable_cachyos_repos 1; pacman -S --needed --noconfirm linux-cachyos linux-cachyos-headers cachyos-settings; pressanykey ;;
			"guitools")
				local tu=""
				check_regular_user 2>/dev/null && tu="${target_user}"
				install_cachy_update_and_replacements "" "${tu}"
				pacman -S --needed --noconfirm paru fuse2 fuse3 squashfuse 2>/dev/null || true
				for pkg in cachyos-packageinstaller cachyos-kernel-manager cachyos-sysctl-manager cachyos-hello scx-manager scx-scheds scx-tools; do
					pacman -S --needed --noconfirm "${pkg}" 2>/dev/null || true
				done
				pressanykey
			;;
			"gaming") cachyos_install_gaming_local; pressanykey ;;
			"schedulers") apply_adios_ioscheduler ""; pressanykey ;;
			"sysctl") apply_sysctl_tweaks ""; pressanykey ;;
			"zram") configure_zram ""; pressanykey ;;
			"ananicy")
				pacman -S --needed --noconfirm ananicy-cpp cachyos-ananicy-rules 2>/dev/null || pacman -S --needed --noconfirm ananicy-cpp 2>/dev/null || true
				systemctl enable --now ananicy-cpp.service 2>/dev/null || true
				pressanykey
			;;
			"scx")
				configure_scx_loader ""
				pressanykey
			;;
			"mirrors")
				if grep -q "\[cachyos" /etc/pacman.conf && pacman -S --needed --noconfirm cachyos-rate-mirrors 2>/dev/null; then
					cachyos-rate-mirrors || true
				else
					pacman -S --needed --noconfirm reflector
					reflector --country Germany,France --latest 15 --protocol https --sort rate --save /etc/pacman.d/mirrorlist
				fi
				pressanykey
			;;
			"mkinitcpio") optimize_mkinitcpio_plymouth "" 0; pressanykey ;;
		esac
	fi
}

post_menu_virt(){
	local target_u=""
	if check_regular_user 2>/dev/null; then
		target_u="${target_user}"
	fi

	local options=()
	options+=("full" "${txtvirtfull}")
	options+=("full_boxes" "${txtvirtfullboxes}")
	options+=("kvm" "${txtvirtkvmonly}")
	options+=("podman" "${txtvirtpodmanonly}")
	options+=("ai_quadlets" "${txtvirtaiquadlet}")
	options+=("cockpit" "${txtvirtcockpitonly}")
	options+=("vmware" "${txtvirtvmwareonly}")

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtvirttitle}" --menu "${txtvirtdesc}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		clear
		case "${sel}" in
			"full")
				install_kvm_libvirt_suite "" "${target_u}" 0
				install_podman_nvidia_suite "" "${target_u}"
				install_cockpit_suite "" "${target_u}"
			;;
			"full_boxes")
				install_kvm_libvirt_suite "" "${target_u}" 1
				install_podman_nvidia_suite "" "${target_u}"
				install_cockpit_suite "" "${target_u}"
			;;
			"kvm")
				install_kvm_libvirt_suite "" "${target_u}" 0
			;;
			"podman")
				install_podman_nvidia_suite "" "${target_u}"
			;;
			"ai_quadlets")
				if check_regular_user; then
					install_podman_ai_quadlets "" "${target_user}"
				fi
			;;
			"cockpit")
				install_cockpit_suite "" "${target_u}"
			;;
			"vmware")
				install_kernel_headers_and_dkms_local
				install_vmware_workstation_suite "" "${target_u}"
			;;
		esac
		pressanykey
		dialog --backtitle "${apptitle}" --title "OK" --msgbox "${txtvirtsuccess}" 0 0
	fi
}

post_menu_apps(){
	local options=()
	options+=("firefox" "Firefox Web Browser (+ pack FR auto)" on)
	options+=("google-chrome" "Google Chrome" off)
	options+=("vivaldi" "Vivaldi + codecs multimédia" on)
	options+=("chromium" "Chromium" off)
	options+=("bitwarden" "Bitwarden Password Manager" on)
	options+=("libreoffice-fresh" "LibreOffice Fresh (+ pack FR auto)" off)
	options+=("vlc" "VLC Media Player" on)
	options+=("mpv" "MPV Video Player" on)
	options+=("smplayer" "SMPlayer" off)
	options+=("fastfetch" "Fastfetch (lancé auto dans .bashrc)" on)
	options+=("btop" "Moniteur CPU/RAM/Disque btop" on)
	options+=("htop" "Moniteur interactif htop" on)
	options+=("nvtop" "Moniteur GPU (AMD/Intel/NVIDIA)" on)
	options+=("inxi" "Infos matériel CLI" on)
	options+=("nmon" "Performance monitor" off)
	options+=("7zip" "Archives 7z (remplace p7zip)" on)
	options+=("unrar" "Archives RAR" on)
	options+=("wl-clipboard" "Presse-papiers CLI Wayland (wl-copy / wl-paste)" on)
	options+=("lm_sensors" "Sondes matérielles & températures (sensors)" on)
	options+=("mtr" "Diagnostic réseau combiné ping + traceroute" off)
	options+=("iperf3" "Benchmark débit réseau LAN/Wi-Fi" off)
	options+=("ethtool" "Diagnostic interfaces Ethernet" off)
	options+=("kitty" "Terminal GPU Kitty" off)
	options+=("flatpak:com.usebottles.Bottles" "Flatpak : Bottles (Environnements Wine/Jeux)" off)
	options+=("flatpak:com.github.tchx84.Flatseal" "Flatpak : Flatseal (Permissions Flatpak)" off)
	options+=("flatpak:io.github.giantpinkrobots.flatsweep" "Flatpak : Flatsweep (Nettoyage résidus Flatpak)" off)
	options+=("flatpak:io.github.mfat.sshpilot" "Flatpak : SSH Pilot (Client SSH graphique)" off)
	options+=("flatpak:io.github.DenysMb.Kontainer" "Flatpak : Kontainer (GUI Distrobox Qt/KDE)" off)
	options+=("flatpak:com.ranfdev.DistroShelf" "Flatpak : DistroShelf (GUI Distrobox)" off)
	options+=("flatpak:io.github.dvlv.boxbuddyrs" "Flatpak : BoxBuddy (GUI Distrobox)" off)
	options+=("flatpak:so.libdb.dissent" "Flatpak : Dissent (Client Discord GTK4)" off)
	options+=("flatpak:org.localsend.localsend_app" "Flatpak : LocalSend (Partage fichiers LAN)" off)

	local sel
	sel=$(dialog --backtitle "${apptitle}" --title "${txtappstitle}" --checklist "${txtappsdesc}" 0 0 0 \
		"${options[@]}" 3>&1 1>&2 2>&3)
	if [ "$?" = "0" ]; then
		clear
		local pacman_pkgs="" aur_pkgs="" flatpak_pkgs=""
		for itm in ${sel}; do
			local clean_pkg=$(echo "${itm}" | sed 's/"//g')
			case "${clean_pkg}" in
				"google-chrome")
					pacman -Si google-chrome &>/dev/null && pacman_pkgs+=" google-chrome" || aur_pkgs+=" google-chrome"
				;;
				"vivaldi") pacman_pkgs+=" vivaldi vivaldi-ffmpeg-codecs" ;;
				"smplayer") pacman_pkgs+=" smplayer smplayer-themes smplayer-skins" ;;
				flatpak:*) flatpak_pkgs+=" ${clean_pkg#flatpak:}" ;;
				*) pacman_pkgs+=" ${clean_pkg}" ;;
			esac
		done

		[ -n "${pacman_pkgs}" ] && pacman -S --needed --noconfirm ${pacman_pkgs}
		if [ -n "${aur_pkgs}" ] && check_regular_user; then
			install_aur_pkgs_local "${target_user}" ${aur_pkgs}
		fi
		if [ -n "${flatpak_pkgs}" ]; then
			pacman -S --needed --noconfirm flatpak 2>/dev/null || true
			flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
			for fp_app in ${flatpak_pkgs}; do
				flatpak install --system --noninteractive -y flathub "${fp_app}" 2>/dev/null || true
			done
		fi

		if [ "${lang}" = "fr" ] || grep -qi "^LANG=.*fr" /etc/locale.conf 2>/dev/null; then
			[[ "${pacman_pkgs}" == *"firefox"* ]] && pacman -S --needed --noconfirm firefox-i18n-fr 2>/dev/null || true
			[[ "${pacman_pkgs}" == *"libreoffice-fresh"* ]] && pacman -S --needed --noconfirm libreoffice-fresh-fr 2>/dev/null || true
			pacman -S --needed --noconfirm hunspell 2>/dev/null || true
		fi
		if [[ "${pacman_pkgs}" == *"fastfetch"* ]] || command -v fastfetch &>/dev/null; then
			configure_fastfetch_bashrc ""
		fi
		if [[ "${pacman_pkgs}" == *"vivaldi"* ]] || [[ "${pacman_pkgs}" == *"google-chrome"* ]] || [[ "${aur_pkgs}" == *"google-chrome"* ]]; then
			configure_chromium_wayland_flags "" ""
		fi
		pressanykey
	fi
}

post_menu_aur(){
	check_regular_user || return 1
	if dialog --backtitle "${apptitle}" --title "${txtaurtitle}" --yesno "${txtaurdesc}" 0 0; then
		clear
		install_yay_local "${target_user}"
		pressanykey
	fi
}

post_menu_secureboot(){
	if dialog --backtitle "${apptitle}" --title "${txtsecureboottitle}" --defaultno --yesno "${txtsecurebootdesc}" 0 0; then
		clear
		configure_secure_boot_sbctl
		pressanykey
	fi
}

post_menu_eac(){
	if dialog --backtitle "${apptitle}" --title "${txteactitle}" --defaultno --yesno "${txteacdesc}" 0 0; then
		clear
		configure_cachyos_eac_v2
		pressanykey
	fi
}

menu_postinstall(){
	local default_item="1"
	while true; do
		local options=()
		options+=("1" "${txtlangmenu}")
		options+=("2" "${txtpacmanmenu}")
		options+=("3" "${txtusermenu}")
		options+=("4" "${txtgpumenu}")
		options+=("5" "${txtaudiomenu}")
		options+=("6" "${txtdemenu}")
		options+=("7" "${txtfontsmenu}")
		options+=("8" "${txtservicesmenu}")
		options+=("9" "${txttuxedomenu}")
		options+=("10" "${txtcachyosmenu}")
		options+=("11" "${txtvirtmenu}")
		options+=("12" "${txtappsmenu}")
		options+=("13" "${txtaurmenu}")
		options+=("14" "${txtsecurebootmenu}")
		options+=("15" "${txteacmenu}")
		options+=("16" "${txtdiagmenu}")
		options+=("17" "${txtreboot}")

		local sel
		sel=$(dialog --backtitle "${apptitle}" --title "${txtpostmainmenu}" \
			--cancel-button "${txtexit}" --default-item "${default_item}" \
			--menu "" 0 0 0 "${options[@]}" 3>&1 1>&2 2>&3)
		if [ "$?" != "0" ]; then
			rm -f /etc/sudoers.d/99-archx-temp 2>/dev/null || true
			clear
			break
		fi

		case "${sel}" in
			"1") menu_language; default_item="2" ;;
			"2") post_menu_pacman; default_item="3" ;;
			"3") post_menu_user; default_item="4" ;;
			"4") post_menu_gpu; default_item="5" ;;
			"5") post_menu_audio; default_item="6" ;;
			"6") post_menu_de; default_item="7" ;;
			"7") post_menu_fonts; default_item="8" ;;
			"8") post_menu_services; default_item="9" ;;
			"9") post_menu_tuxedo; default_item="10" ;;
			"10") post_menu_cachyos; default_item="11" ;;
			"11") post_menu_virt; default_item="12" ;;
			"12") post_menu_apps; default_item="13" ;;
			"13") post_menu_aur; default_item="14" ;;
			"14") post_menu_secureboot; default_item="15" ;;
			"15") post_menu_eac; default_item="16" ;;
			"16")
				clear
				run_archx_diagnostics
				pressanykey
				default_item="17"
			;;
			"17")
				if dialog --backtitle "${apptitle}" --title "${txtreboot}" --yesno "${txtreboot} ?" 0 0; then
					rm -f /etc/sudoers.d/99-archx-temp 2>/dev/null || true
					clear
					reboot
					break
				fi
			;;
		esac
	done
}
