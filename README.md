# archx — Arch extended Installer & Post-Install Suite

>**Arch eXtended (`archx`) — Installateur modulaire arch, Gaming, Virtualisation KVM & Podman CDI**  
> *Projet personnel moderne, inspiré à l'origine des scripts historiques `archfi` / `archdi` de [MatMoul](https://github.com/MatMoul), entièrement repensé et unifié autour d'un point d'entrée unique.*

>*Il n'a pas pour but de faire concurrence. C'est un délire personnel, qui répond à un besoin personnel...
J'en avais un peu marre de réinstaller tout mon bazar, et même si j'aurais pu faire du Ansible ou autre, je me suis rappelé des scripts de [MatMoul](https://github.com/MatMoul)...
Ça a vite dépassé le simple duo de scripts, et à y regarder de plus près, on n'y retrouve plus trop la source d'inspiration, hormis les menus et certains choix comme les gestionnaires de partitionnement... mais c'est pas grave.
Ça fonctionne pour moi et c'est l'essentiel..*

>*bon plus j'en rajoute et plus j'ai envie d'en rajouter... pour l'instant c'est gerable mais ca va surement devenir une usine a gaz !!!*

---

## Architecture & Arborescence

Un **seul script (`./archx`)** s'appuyant sur des modules découpés par domaine (zéro duplication entre le mode guidé, la post-installation et les profils automatiques) :

```text
archx                          # Point d'entrée unique (Live ISO, Post-Install, --check, --preset)
archx-preset.conf.example      # Modèle de profil de présélection TUXEDO (copier en archx-preset.conf, ignoré par Git)
build-iso.sh                   # Constructeur d'ISO Live 100% UEFI (mkarchiso, ZSTD, autostart tty1)
assets/refind/                 # refind.conf optimisé + thème OLED (refind-theme-oled-me) + os_arch.png
lib/
├── i18n.sh                    # Interface bilingue intégrée (Français par défaut + Anglais)
├── common.sh                  # Pré-vol UEFI/NTP/Wi-Fi, CachyOS/cachy-update, ZRAM LZ4, Sysctl/BBR, scx_loader, journald, UFW, TCC, KVM/Bridge, Podman CDI, Cockpit, VMware, --check
├── disk.sh                    # Partitionnement 100% GPT/UEFI, exclusion clé USB Live, Dual-Boot ESP, Btrfs Lab/Snapshots, LUKS
├── bootloaders.sh             # Bootloaders 100% UEFI : GRUB EFI, rEFInd (+ thème OLED + hooks Pacman), Limine, systemd-boot
├── base.sh                    # Installation guidée / semi-auto (mode CLI minimal / serveur ou transition vers Post-Install)
├── postinstall.sh             # Menu Post-Installation, Maintenance & Diagnostic sur OS installé ou chroot
└── stellaris.sh               # Profils Full-Auto TUXEDO Stellaris (GNOME, Plasma 6, Cinnamon Wayland, COSMIC) + support Preset
```

### Détection automatique du contexte
- **Sur Live ISO Arch Linux** (`/run/archiso` détecté) :
  1. **Mode Guidé / Semi-Auto** : partitionnement GPT/UEFI → base & noyau → configuration → bootloader UEFI → au choix : **rester en CLI minimal / serveur** ou enchaîner sur le menu **Post-Installation**.
  2. **Full Auto : TUXEDO Stellaris — GNOME (Wayland)** (`./archx --stellaris-gnome`).
  3. **Full Auto : TUXEDO Stellaris — KDE Plasma 6 (Wayland)** (`./archx --stellaris-plasma`).
  4. **Full Auto : TUXEDO Stellaris — Cinnamon (Wayland uniquement)** (`./archx --stellaris-cinnamon`).
  5. **Full Auto : TUXEDO Stellaris — COSMIC (Wayland)** (`./archx --stellaris-cosmic`).
- **Sur un système Arch déjà installé** (hors ISO Live, ou `sudo archx --post`) : ouvre directement le **Menu Post-Installation & Maintenance**.

---

## Priorité des Dépôts & Provenance des Pilotes

### 1. Ordre strict de priorité Pacman (`/etc/pacman.conf`)
Les dépôts CachyOS (avec détection automatique `x86_64_v3` ou `x86_64_v4` et `SigLevel = PackageRequired`) sont **insérés en tête de `/etc/pacman.conf`**, strictement **avant** les dépôts officiels Arch Linux :

```ini
1. [cachyos-v3] / [cachyos-v4]       ← Priorité maximale (paquets optimisés CPU)
2. [cachyos-core-v3] / [cachyos-core-v4]
3. [cachyos-extra-v3] / [cachyos-extra-v4]
4. [cachyos]                         ← Outils & kernel/gaming CachyOS
5. [core]                            ← Arch Linux officiel
6. [extra]                           ← Arch Linux officiel
7. [multilib]                        ← Compatibilité 32-bit (Steam / Wine / Vulkan)
```

Conséquence directe : tous les paquets patchés et recompilés par CachyOS (ex. **`mutter`** avec les derniers correctifs tearing/Wayland, **`mesa`**, **`linux-cachyos`**, **`nvidia-utils`**, **`zlib-ng-compat`**, **`heroic-games-launcher`**, **`cachyos-packageinstaller`**, **`cachy-update`**, **`gnome-shell-extension-dash-to-dock`**) sont installés **en priorité depuis les dépôts CachyOS**.
Les remplacements amont (`zlib` → `zlib-ng-compat`, `lib32-zlib` → `lib32-zlib-ng-compat`) et **`cachy-update`** sont appliqués automatiquement dès l'installation.

### 2. Provenance des pilotes spécifiques (GPU & Matériel TUXEDO)

| Composant | Paquets installés | Source / Dépôt | Configuration associée |
| :--- | :--- | :--- | :--- |
| **Noyau & DKMS** | `linux-cachyos`, `linux-cachyos-headers`, `dkms`, `cachyos-settings` | **Dépôt CachyOS** (`v3`/`v4`) | En-têtes + DKMS prêts pour tous les modules hors-arbre |
| **GPU NVIDIA (RTX 5090 / 40xx / 30xx)** | `linux-cachyos-nvidia-open` *(fallback `nvidia-open-dkms`)*, `nvidia-utils`, `lib32-nvidia-utils`, `nvidia-settings`, `nvidia-prime`, `libva-nvidia-driver`, `opencl-nvidia`, `cuda` | **Dépôt CachyOS** *(prioritaire)* + Arch `[extra]`/`[multilib]` | `/etc/modprobe.d/nvidia.conf` (`modeset=1 fbdev=1`, `NVreg_PreserveVideoMemoryAllocations=1`, `NVreg_EnableAggressiveVblank=1`), services `nvidia-suspend`, `nvidia-hibernate`, `nvidia-resume` et **`nvidia-powerd`** (Dynamic Boost 175W) |
| **GPU Intel / AMD (auto-détecté)** | **Intel** : `mesa`, `lib32-mesa`, `intel-media-driver`, `libva-intel-driver`, `vulkan-intel`, `lib32-vulkan-intel`, `intel-compute-runtime`, `vpl-gpu-rt` — **AMD** : `mesa`, `lib32-mesa`, `vulkan-radeon`, `lib32-vulkan-radeon` | **Dépôt CachyOS** *(prioritaire)* | Auto-détection CPU (`intel-ucode`/`amd-ucode`) & GPU (`lspci`) : stack hybride Optimus / MUX ou mono-GPU complète avec `prime-run` & VA-API |
| **Manettes Xbox One / Series X\|S** | `xpadneo-dkms` *(Bluetooth)* | **Dépôt CachyOS** *(DKMS)* | Compilé automatiquement pour le noyau actif (`linux-cachyos-headers` + `dkms`) |
| **Matériel TUXEDO (Stellaris)** | `tuxedo-drivers-dkms`, `tuxedo-control-center-bin` | **CachyOS / AUR** *(via `yay`)* | Masquage des services concurrents (`power-profiles-daemon`, `tuned`, `tuned-ppd`, `tlp`, `auto-cpufreq`), activation de `tccd.service` & `tccd-sleep.service` |
| **Fine-tuning TCC automatique** | Service 1er démarrage `archx-tcc-setup.service` (`/usr/local/bin/archx-tcc-configure`) | Généré par `archx` | Sauvegarde `/etc/tcc/settings.bak`, passe la batterie en **`Reduced capacity` (~90 %, `"chargingProfile": "balanced"`)**, désactive le contrôle rétroéclairage clavier de `tccd` (`"keyboardBacklightControlEnabled": false`) pour éviter tout conflit avec l'OS, et retarde le tray TCC de **3 s** dans `~/.config/autostart/` |

---

## Tweaks Système, Noyau & Fine-Tuning

### 1. Paramètres Noyau Perf / Lab / Silent Boot (Kernel 7.3+ / `linux-cachyos`)
Appliqués **d'office** en Full-Auto GNOME & Plasma (et proposés **en option** en mode manuel guidé) sur tous les bootloaders UEFI, avec une **entrée Fallback verbeuse** dépourvue des options silencieuses pour le débogage :

| Paramètre | Rôle |
| :--- | :--- |
| `rootfstype=btrfs` *(si racine Btrfs)* | Évite au noyau de sonder d'autres systèmes de fichiers au boot |
| `quiet splash loglevel=0 rd.udev.log_level=0 systemd.show_status=false vt.global_cursor_default=0` | Démarrage silencieux et sans curseur vers Plymouth `spinner` |
| `nowatchdog nmi_watchdog=0` | Désactive les timers watchdog matériels/NMI inutiles |
| `zswap.enabled=0` | Empêche toute double compression mémoire (`zswap` désactivé au profit de ZRAM) |
| `mitigations=off` | Performances maximales CPU/syscalls/VM (gain marqué sur Intel 11e/14e gen & Lab) |
| `ibt=off` | Évite les blocages Intel CET/IBT avec les modules hors-arbre (`vmmon` VMware, DKMS) |
| `split_lock_detect=off` | Complète `kernel.split_lock_mitigate=0` dès le boot sur Intel 11e/14e/275HX |
| `rcutree.enable_rcu_lazy=1` | Réduit les réveils CPU en idle sur PC portable |
| `pcie_aspm=off` | Stabilité maximale du Wi-Fi 7 (Intel BE200) et des périphériques PCIe |
| `nvme_core.default_ps_max_latency_us=0` | Désactive les états de sommeil profonds APST sur NVMe (Samsung 990 Pro) |
| `nvidia.NVreg_DynamicPowerManagement=0x00` | Supprime les micro-freezes D3cold au réveil du GPU NVIDIA sur le bureau |
| `nvidia-drm.modeset=1 nvidia-drm.fbdev=1` | Requis pour Wayland, KMS et Plymouth sur NVIDIA |

### 2. ZRAM, Disque, Sysctl & Initramfs
- **ZRAM Swap en RAM (`lz4`)** : `/etc/systemd/zram-generator.conf` (`zram-size = ram`, **`compression-algorithm = lz4`**, `swap-priority = 100`) + `/etc/sysctl.d/99-zram.conf` (`vm.swappiness = 180`, `vm.watermark_boost_factor = 0`, `vm.watermark_scale_factor = 125`, `vm.page-cluster = 0`).
- **Scheduler I/O `adios`** : `/etc/udev/rules.d/60-ioschedulers.rules` appliquant **`adios`** sur NVMe/SSD (`rotational=0`) et **`bfq`** sur HDD (`rotational=1`), + `fstrim.timer`.
- **Sysctl Gaming & Réseau** :
  - `/etc/sysctl.d/99-splitlock.conf` : `kernel.split_lock_mitigate=0` et `vm.max_map_count = 2147483642`.
  - `/etc/sysctl.d/99-network-bbr.conf` : **`net.core.default_qdisc = fq`** et **`net.ipv4.tcp_congestion_control = bbr`** (débit et latence optimisés).
  - **Cache DNS local `dnsmasq` (via NetworkManager)** : `/etc/NetworkManager/conf.d/00-dnsmasq.conf` + `/etc/NetworkManager/dnsmasq.d/00-archx-cache.conf` (`bind-interfaces`, `listen-address=127.0.0.1`, `except-interface=virbr0`, `cache-size=10000`, `min-cache-ttl=300`, `all-servers`, DNS amont **`1.1.1.1` / `9.9.9.9`**) — accélère nettement les téléchargements Steam, la navigation web et `pacman`, tout en restant 100 % isolé du bridge KVM `virbr0`.
  - `/etc/sysctl.d/99-disable-ipv6.conf` : désactivation propre d'IPv6 sur toutes les interfaces réseau (`all=1`, `default=1`) tout en conservant `lo=0` (`::1`) pour ne jamais casser Podman, Cockpit ou libvirt.
  - `/etc/sysctl.d/99-libvirt-bridge.conf` : `net.ipv4.ip_forward = 1`.
- **Initramfs ultra-rapide & Plymouth** : `/etc/mkinitcpio.conf` optimisé (`MODULES=(nvme nvidia nvidia_modeset nvidia_uvm nvidia_drm)`, `HOOKS=(systemd autodetect microcode modconf kms keyboard sd-vconsole plymouth block [sd-encrypt] filesystems)`, `COMPRESSION="lz4"`, `COMPRESSION_OPTIONS=(-1)`, `MODULES_DECOMPRESS="yes"`) + Plymouth thème **`spinner`** (démarrage précoce dès KMS et clavier AZERTY actif dès l'initramfs/LUKS).
- **Ordonnanceur CPU BPF (`sched-ext`)** : `scx-scheds`, `scx-tools` & `scx-manager` avec **`scx_loader.service`** activé et configuré sur **`scx_bpfland` (`Auto`)** dans `/etc/scx_loader.toml` (fluide et éprouvé sur hybrides Intel 275HX / 14900HX, basculable à chaud vers `scx_lavd` via `scx-manager`).
- **Priorisation, Anti-Freeze, Compilation, Logs & Santé NVMe** : `ananicy-cpp` + `cachyos-ananicy-rules`, **`earlyoom`** (protection anti-freeze RAM/ZRAM préservant les compositeurs & KVM/QEMU), **`MAKEFLAGS="-j$(nproc)"`** dans `/etc/makepkg.conf` (compilation AUR/DKMS multi-cœurs), journal `systemd-journald` plafonné à **`200M`** (`/etc/systemd/journald.conf.d/00-archx-size.conf`), `smartmontools` (`smartd`) + `nvme-cli` + `fwupd` (santé NVMe & firmwares LVFS), boîte à outils Lab CLI (`wl-clipboard`, `lm_sensors`, `mtr`, `iperf3`, `ethtool`, `usbutils`, `pciutils`), `paccache.timer`, Reflector (`Germany,France`, 15 miroirs HTTPS), `ParallelDownloads = 10`, `Color`, `ILoveCandy`.

---

## Partitionnement 100 % UEFI / GPT & Bootloaders

- **Garde-fou 100 % UEFI** (`/sys/firmware/efi/efivars` obligatoire, zéro reliquat Legacy BIOS/MBR/Syslinux).
- **Sécurité Live ISO** : contrôles pré-vol (NTP + réseau + assistant Wi-Fi `dialog`/`iwctl`), affichage `MODÈLE + BUS`, **exclusion automatique de la clé USB Live**, et **filtrage strict `part`/`crypt`** dans la sélection de partitions (impossible de formater un disque entier par erreur).
- **Partitionnement & Dual-Boot** : ESP FAT32 2 Go (avec option de **conservation d'une ESP existante sans formatage**), swap disque optionnel (non par défaut pour ZRAM), option **`/home` séparé** (ou conservation d'un `/home` existant), **Btrfs** standard (`compress=zstd:1` + `@snapshots`) ou **mode Lab `nodatacow,nodatasum` sans snapshots** (`@`, `@home`, `@var_log`, `@pkg`), Ext4, XFS, F2FS et **LUKS**.
- **4 Bootloaders UEFI** :
  - **rEFInd EFI** : optimisé (`timeout 3`, `use_nvram false`, `resolution max`, `scanfor internal,manual`, `dont_scan_dirs EFI/boot, EFI/tools, EFI/Microsoft`), thème OLED customisé (`refind-theme-oled-me`), copie dynamique de `icons_custo/os_arch.png` vers `/boot/<vmlinuz-du-noyau>.png`, et **2 hooks Pacman persistants** (`95-archx-refind-icons.hook` pour tout futur noyau ajouté + `96-archx-refind-upgrade.hook` pour maintenir `refind_x64.efi` à jour).
  - **GRUB EFI** (`os-prober` Dual-Boot + `grub-btrfs` si `@snapshots` actif).
  - **Limine EFI** (+ `limine-snapper-sync` si `@snapshots` actif).
  - **systemd-boot EFI**.

---

## Gaming, Logiciels & Bureaux (Full-Auto GNOME, KDE Plasma 6, Cinnamon Wayland & COSMIC)

### 1. Socle commun Full-Auto (4 bureaux Wayland)
- **Connexion automatique (Auto-login optionnel)** : configurable interactivement ou via `PRESET_AUTOLOGIN="1"` dans `archx-preset.conf` (ou `presets/*.conf`) pour ouvrir automatiquement la session utilisateur par défaut au démarrage sur les 4 gestionnaires de connexion (**GDM** pour GNOME / Cinnamon Wayland, **SDDM** pour Plasma, **`cosmic-greeter`** pour COSMIC), avec option **`PRESET_UNLOCK_KEYRING="1"`** pour supprimer les popups de déverrouillage trousseau en mode lab.
- **CachyOS Package Installer 2.0 & Outils GUI** : **`cachyos-packageinstaller`** (avec runtime complet AppImage `fuse2` + `fuse3` + `squashfuse`, Flatpak + Flathub, et backend AUR **`paru`** + `yay`), **`cachy-update`**, `cachyos-kernel-manager`, `cachyos-sysctl-manager`, `cachyos-hello`, `scx-manager`, `scx-scheds`, `scx-tools`.
- **Pack Gaming CachyOS Complet** : `cachyos-gaming-meta`, `cachyos-gaming-applications`, **`wine-cachyos`** (`winetricks`, `wine-mono`, `wine-gecko`), **`proton-cachyos-native`**, **`proton-cachyos-slr`**, `umu-launcher`, `steam` (+ **Steam Download Booster** `~/.steam/steam/steam_dev.cfg`), `lutris`, **`Bottles`** *(Flatpak officiel `com.usebottles.Bottles`)*, **`heroic-games-launcher`** *(dépôt CachyOS)*, **`lsfg-vk`** *(Lossless Scaling Frame Generation Vulkan + GUI Configure lsfg-vk depuis le dépôt CachyOS — d'office en Full-Auto, en option dans le pack Gaming manuel)*, **`xpadneo-dkms`**, `gamescope`, `gamemode` (+ `/etc/gamemode.ini` `renice=10`, `ioprio=0`), `mangohud`, `goverlay`, module **`ntsync`**, limites `/etc/security/limits.d/99-gaming.conf` (`nofile=1048576`, `memlock=unlimited`, `nice=-20`), et **cache shaders NVIDIA illimité** (`__GL_SHADER_DISK_CACHE=1`, `__GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1`, `__GL_SHADER_DISK_CACHE_SIZE=1000000000000` + surcharge de `30-cachyos-settings.conf`).
- **Audio, Codecs, Polices, Applications & Réseau** : PipeWire complet, codecs GStreamer/FFmpeg/AV1/x264/x265/DVD, polices complètes (Noto, CJK, Emoji, DejaVu, Liberation, Ubuntu, Fira Code, JetBrains Mono, Roboto), applications découplées du socle bureau (résilience rolling Arch : `firefox` FR, `google-chrome`, `vivaldi` + codecs, `bitwarden`, `vlc`, `mpv`, `btop`, `htop`, `nvtop`, `inxi`, `nmon`, `7zip`, `unrar`, `fastfetch` dans `~/.bashrc` uniquement), Bluetooth, CUPS + HPLIP, `NetworkManager` avec backend **`iwd`** + cache DNS `dnsmasq`, et pare-feu **UFW** (`deny incoming` + `mDNS`, `KDE Connect`/`GSConnect`, `LocalSend`, **Cockpit `9090/tcp`**, et forwarding **`virbr0`**).
- **Journal persistant** : `/var/log/archx-stellaris-<de>-install.log` + chronomètre et bilan des erreurs.

### 2. Spécificités & Fine-Tuning GNOME (Full-Auto)
- **Thème, Extensions & Réseau** : `adw-gtk-theme` (`adw-gtk3-dark` + `prefer-dark`), `gnome-shell-extension-appindicator`, `extension-manager`, **`gnome-shell-extension-dash-to-dock`** *(dépôt CachyOS)* activés d'office, et **`nm-connection-editor`** (éditeur avancé NetworkManager, installé également en mode GNOME manuel).
- **Dash to Dock configuré** : affiché sur **tous les écrans**, position **Bas**, masquage intelligent actif, taille max **90 %**, icônes **48 px**, **bouton d'applications à gauche** (`show-apps-at-top=true`), corbeille à droite, **opacité dynamique 80 %**, et **démarrage direct sur le bureau** (`disable-overview-on-startup=true`).
- **Icônes épinglées dans le dock** : `Fichiers` → `Google Chrome` → **`CachyOS Package Installer`** *(à la place de GNOME Software)* → `Console` → `Éditeur de texte` → **`Ressources`** *(Flatpak)* → `Machines` (`gnome-boxes`) → `Virt-Manager` (+ corbeille).
- **Flatpaks pré-installés** : **`net.nokyan.Resources`** (*Ressources*), **`com.github.tchx84.Flatseal`** (*Flatseal*), **`io.github.giantpinkrobots.flatsweep`** (*Flatsweep*), **`io.github.mfat.sshpilot`** (*SSH Pilot*), **`com.ranfdev.DistroShelf`** (*DistroShelf*), **`io.github.dvlv.boxbuddyrs`** (*BoxBuddy*), **`so.libdb.dissent`** (*Dissent*), **`org.localsend.localsend_app`** (*LocalSend*) et `org.gtk.Gtk3theme.adw-gtk3-dark` + service 1er démarrage `archx-flatpak-gpu.service` pour récupérer automatiquement les runtimes GPU NVIDIA/VA-API correspondants.
- **GNOME Text Editor** : thème **`Cobalt`**, numéros de ligne, surlignage ligne actuelle, vue d'ensemble (minimap), orthographe activés.
- **Réglages UX GNOME** : **pourcentage de batterie affiché dans la barre supérieure**, boutons **Minimiser / Maximiser** à droite + **centrer les nouvelles fenêtres**, GNOME Software en mises à jour **Manuelles**, verrouillage auto & écran noir désactivés, sons d'alerte désactivés, écran assombri désactivé, pas de veille sur secteur (15 min sur batterie), pavé tactile défilement **Traditionnel** 2 doigts + tap-to-click, recherche externe désactivée, notifications bureau actives (*Ne pas déranger* désactivé) mais **masquées sur l'écran de verrouillage**.
- **Gestionnaire Proton** : **`protonplus`** (GTK4/Libadwaita installé proprement depuis CachyOS avec caches d'icônes rafraîchis).

### 3. Spécificités KDE Plasma 6 (Full-Auto)
- Thème sombre **`BreezeDark`** (`kdeglobals` + `Breeze-Dark` GTK3/GTK4), SDDM en français AZERTY (+ auto-login optionnel `10-archx-autologin.conf`), **`protonup-qt`** (Qt6 depuis CachyOS), **`virt-manager`** (sans `gnome-boxes`), **`cachyos-packageinstaller` 2.0**, et Flatpaks **`Flatseal`**, **`Flatsweep`**, **`SSH Pilot`**, **`DistroShelf`**, **`BoxBuddy`**, **`Dissent`** & **`LocalSend`** + runtimes GPU au 1er boot.

### 4. Spécificités Cinnamon — Wayland uniquement (Full-Auto, socle GTK/GNOME)
- **100 % Wayland forcé** : gestionnaire de connexion **GDM** (`WaylandEnable=true`, session `cinnamon-wayland` par défaut dans AccountsService), masquage de la session X11 `/usr/share/xsessions/cinnamon.desktop` + hook Pacman persistant (`97-archx-cinnamon-wayland-only.hook`).
- **Thèmes & utilitaires complets** : `cinnamon`, `cinnamon-translations`, `nemo` (`nemo-fileroller`, `nemo-image-converter`, `nemo-share`), `xed`, `xreader`, `xviewer`, `adw-gtk-theme` (`adw-gtk3-dark`), `papirus-icon-theme` (`Papirus-Dark`), `nm-connection-editor`, `blueman`, `xdg-desktop-portal-xapp` + `xdg-desktop-portal-gtk`, `gnome-text-editor` (Cobalt), `gnome-software` (mises à jour manuelles), réglages pavé tactile / énergie / sons alignés sur GNOME.
- **Socle applicatif GTK (identique à GNOME)** : **`protonplus`** (GTK4/Libadwaita), **`gnome-boxes`** + `virt-manager`, et le pack Flatpak complet (**`Flatseal`**, **`Flatsweep`**, **`SSH Pilot`**, **`DistroShelf`**, **`BoxBuddy`**, **`Dissent`**, **`LocalSend`**, **`net.nokyan.Resources`** *Ressources* + `org.gtk.Gtk3theme.adw-gtk3-dark`).

### 5. Spécificités COSMIC Desktop — Wayland natif (Full-Auto, socle Plasma)
- **Suite COSMIC officielle Arch Linux** : `cosmic-session`, `cosmic-comp`, `cosmic-greeter` (+ `cosmic-greeter-daemon`), `cosmic-panel`, `cosmic-launcher`, `cosmic-applets`, `cosmic-files`, `cosmic-terminal`, `cosmic-text-editor`, `cosmic-store`, `cosmic-settings`, `cosmic-theme-bundles`, `cosmic-wallpapers`, `xdg-desktop-portal-cosmic` (sans `cosmic-initial-setup` pour arriver directement sur le bureau préconfiguré en **thème sombre** et **AZERTY FR**).
- **Socle applicatif (identique à Plasma)** : **`protonup-qt`** (Qt6), **`virt-manager`** (sans `gnome-boxes`), `nm-connection-editor`, **`cachyos-packageinstaller` 2.0**, et le pack Flatpak **`Flatseal`**, **`Flatsweep`**, **`SSH Pilot`**, **`DistroShelf`**, **`BoxBuddy`**, **`Dissent`** & **`LocalSend`** + runtimes GPU au 1er boot.

---

## Virtualisation, Conteneurs IA/Lab & Cockpit

Déployés **automatiquement sans question** en Full-Auto GNOME & Plasma, et via un **menu dédié** dans le mode manuel (`archx --post`) :
- **QEMU / KVM + Libvirt + Bridge `virbr0`** : `qemu-full`, `libvirt`, `libvirt-dbus`, `virt-manager`, `virt-viewer`, `edk2-ovmf`, `dnsmasq`, `vde2`, `openbsd-netcat`, `dmidecode`, `libguestfs`, `swtpm` (TPM 2.0 / Win11), `iptables` (backend nft), `nftables`, + **`gnome-boxes`** sous GNOME/Cinnamon. Configuration complète : `/etc/libvirt/network.conf` (`firewall_backend = "iptables"`), `/etc/qemu/bridge.conf` (`allow virbr0` / `br0`), `net.ipv4.ip_forward = 1`, `default.xml` garanti + `archx-libvirt-net.service` et règles UFW `virbr0`.
- **VMware Workstation** : `vmware-keymaps` + `vmware-workstation` (+ `fuse2`, `pcsclite`, `gtkmm3`) avec services `vmware-networks-configuration`, `vmware-networks` et `vmware-usbarbitrator` activés.
- **Podman uniquement (sans Docker) + Toolbox / Distrobox + NVIDIA CDI** : `podman`, `podman-compose`, `buildah`, `skopeo`, **`toolbox`**, **`distrobox`**, `slirp4netns`, `fuse-overlayfs`, `netavark`, `aardvark-dns`, **`nvidia-container-toolkit`** + `subuid`/`subgid` rootless + génération automatique de `/etc/cdi/nvidia.yaml` (service premier démarrage + hook Pacman à chaque mise à jour NVIDIA) pour utiliser `--device nvidia.com/gpu=all`.
- **Cockpit complet** : `cockpit`, `cockpit-machines`, `cockpit-packagekit`, `cockpit-pacman`, `cockpit-podman`, `cockpit-storaged`, `packagekit`, `cockpit.socket` activé (interface web sur `https://localhost:9090`, port `9090/tcp` autorisé dans UFW).

---

## Utilisation 

### 1. Construire votre ISO Live 100 % UEFI avec `archx` intégré
Depuis Arch Linux ou WSL2 (`archlinux`), une seule commande vérifie la syntaxe (`bash -n`) de tous les scripts, pré-compile la locale `fr_FR.UTF-8` pendant le build (accents instantanés dès le boot), embarque `archx`, `lib/`, `assets/refind/` (ainsi que votre `archx-preset.conf` et/ou votre dossier `presets/*.conf` en `chmod 600`), supprime les anciennes ISO et génère une image prête à flasher (Ventoy, Rufus, `dd`) qui **démarre directement sur `archx` en AZERTY FR** :

```bash
# Depuis Arch Linux
sudo ./build-iso.sh

# Ou depuis Windows PowerShell via WSL2 archlinux
wsl -d archlinux -u root -- bash /tmp/archfi-modernized/build-iso.sh
# Sortie : ./out/archx-uefi-<date>-x86_64.iso
```

### 2. Lancer depuis une ISO Arch officielle (avec ou sans preset TUXEDO)
```bash
pacman -Sy git
git clone https://github.com/opentux/archfi-modernized.git
cd archfi-modernized
chmod +x archx lib/*.sh

./archx                                          # Menu principal (Guidé CLI/Bureau + Profils Full-Auto)
./archx --stellaris-gnome                        # Accès direct Full-Auto TUXEDO Stellaris (GNOME Wayland)
./archx --stellaris-plasma                       # Accès direct Full-Auto TUXEDO Stellaris (KDE Plasma 6)
./archx --stellaris-cinnamon                     # Accès direct Full-Auto TUXEDO Stellaris (Cinnamon Wayland)
./archx --stellaris-cosmic                       # Accès direct Full-Auto TUXEDO Stellaris (COSMIC Wayland)
./archx --stellaris-gnome --preset mon-preset.conf  # Pré-remplit hostname/user/autologin/bootloader (voir archx-preset.conf.example)
```
> *Astuce* : copiez [`archx-preset.conf.example`](file://archx-preset.conf.example) en `archx-preset.conf` (ignoré par Git) juste à côté avant de lancer `./build-iso.sh` : il sera automatiquement embarqué dans `/root/archx-preset.conf` de l'ISO (et détecté d'office au démarrage), tout en conservant systématiquement la confirmation manuelle du disque.

### 3. Sur un système Arch déjà installé (Post-Install, Maintenance & Diagnostic)
En mode Full-Auto (et post-install chroot), `archx` est **automatiquement installé globalement** dans `/usr/local/bin/archx` :
```bash
sudo archx                 # Ouvre directement le menu Post-Installation & Maintenance
sudo archx --check         # Diagnostic rapide [OK]/[WARN] de toute la stack (CachyOS, ZRAM, adios, BBR, scx, NVIDIA/CDI, virbr0, TCC, UFW...)
sudo ./archx --install     # Installe/met à jour archx globalement dans /usr/local/bin/archx
```

---

## Licence & Crédits
- Inspiré à l'origine de l'ergonomie `dialog` d'`archfi` / `archdi` de [MatMoul](https://github.com/MatMoul).
- Distribué sous licence **GPLv3** ([LICENSE](file://LICENSE)).
