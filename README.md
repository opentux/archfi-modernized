# archx — Arch eXtended Installer & Post-Install Suite

[![Shell Lint & Syntax Check](https://github.com/opentux/archfi-modernized/actions/workflows/lint.yml/badge.svg)](https://github.com/opentux/archfi-modernized/actions/workflows/lint.yml)
[![Arch & CachyOS Package Check](https://github.com/opentux/archfi-modernized/actions/workflows/check-packages.yml/badge.svg)](https://github.com/opentux/archfi-modernized/actions/workflows/check-packages.yml)

**Installateur & suite post-installation 100 % UEFI / GPT pour Arch Linux & CachyOS** — modulaire, bilingue (`FR` / `EN`), orienté **Wayland**, **Gaming**, **Virtualisation KVM** et **Conteneurs Podman + NVIDIA CDI**.

> *Projet personnel, inspiré à l'origine des scripts historiques `archfi` / `archdi` de [MatMoul](https://github.com/MatMoul), entièrement repensé et unifié autour d'un point d'entrée unique.*
>
> *Il n'a pas pour but de faire concurrence. C'est un délire personnel qui répond à un besoin personnel... J'en avais un peu marre de réinstaller tout mon bazar, et même si j'aurais pu faire du Ansible ou autre, je me suis rappelé des scripts de MatMoul. Ça a vite dépassé le simple duo de scripts, et à y regarder de plus près, on n'y retrouve plus trop la source d'inspiration, hormis les menus et certains choix comme les gestionnaires de partitionnement... mais c'est pas grave. Ça fonctionne pour moi et c'est l'essentiel.*
>
> *Bon, plus j'en rajoute et plus j'ai envie d'en rajouter... pour l'instant c'est gérable mais ça va sûrement devenir une usine à gaz !!!*

---

## Sommaire

- [Démarrage rapide](#démarrage-rapide)
- [Les 3 modes d'utilisation](#les-3-modes-dutilisation)
- [Comparatif des 4 profils Full-Auto (Wayland)](#comparatif-des-4-profils-full-auto-wayland)
- [Stockage, Btrfs & Bootloaders UEFI](#stockage-btrfs--bootloaders-uefi)
- [Presets & déploiement multi-machines](#presets--déploiement-multi-machines)
- [Guide Gaming : `archx-game` (Steam, Lutris, Heroic)](#guide-gaming--archx-game-steam-lutris-heroic)
- [Détails techniques (dépôts, noyau, gaming, virtu, TUXEDO)](#détails-techniques)
- [Architecture du dépôt](#architecture-du-dépôt)
- [Licence & Crédits](#licence--crédits)

---

## Démarrage rapide

### Option A — Construire une ISO Live 100 % UEFI clé en main (recommandé)
Depuis Arch Linux ou WSL2 (`archlinux`), `./build-iso.sh` vérifie la syntaxe (`bash -n`), pré-compile `fr_FR.UTF-8`, embarque `archx`, `lib/`, `assets/refind/` (et vos presets locaux en `chmod 600`), puis génère une ISO prête à flasher (Ventoy, Rufus, `dd`) qui **démarre directement sur `archx` en AZERTY FR** :

```bash
# Depuis Arch Linux
sudo ./build-iso.sh

# Depuis Windows (PowerShell) via WSL2 archlinux
wsl -d archlinux -u root --cd /mnt/c/Users/<user>/Downloads/archfi-modernized bash ./build-iso.sh

# Sortie : ./out/archx-uefi-<date>-x86_64.iso
```

### Option B — Lancer depuis une ISO Arch officielle
```bash
pacman -Sy git
git clone https://github.com/opentux/archfi-modernized.git
cd archfi-modernized
chmod +x archx lib/*.sh
./archx
```

### Option C — Sur un système Arch déjà installé (Post-Install, Maintenance & Diagnostic)
En mode Full-Auto (ou via `sudo ./archx --install`), `archx` est installé globalement dans `/usr/local/bin/archx` :

```bash
sudo archx                  # Ouvre directement le menu Post-Installation & Maintenance
sudo archx --check          # Diagnostic complet [OK]/[WARN] (CachyOS, ZRAM, adios, BBR, Wi-Fi, scx, thermald, DKMS, GPU/CDI/powerd, PipeWire, Chromium Wayland, virbr0/NoCOW, UFW, UEFI BootOrder/fallback, .pacnew...)
archx-clean                 # Nettoyage complet : /var/cache/pacman/pkg/download-*, paccache -rk2/-ruk0, cache AUR (yay/paru), orphelins & Flatpaks inutilisés (alias: sudo archx --clean)
sudo archx --chroot         # Mode secours sur ISO Live : monte un Arch existant (Btrfs @ / LUKS / ESP) et ouvre arch-chroot /mnt
sudo archx --snapshot-pkglist [dossier]  # Exporte les listes de paquets (repo/AUR/Flatpak) et fichiers de conf clés (/etc/tcc/settings, /etc/tcc/profiles, scx, gamemode...)
sudo archx --update         # Met à jour archx depuis GitHub (master) — pratique sur la clé Live en RAM sans reconstruire l'ISO
sudo archx --lang en        # Force l'interface en anglais
```

---

## Les 3 modes d'utilisation

`archx` détecte automatiquement s'il tourne sur un **Live ISO** (`/run/archiso`) ou sur un **système installé** :

1. **Installation Guidée / Semi-Auto** (`./archx`)
   Partitionnement GPT/UEFI → système de base & noyau → configuration (locale, utilisateur, fstab, tweaks) → bootloader UEFI → au choix : **rester en CLI minimal / serveur** ou enchaîner sur le menu **Post-Installation**.
2. **Profils Full-Auto Wayland** (`--stellaris-gnome`, `--stellaris-plasma`, `--stellaris-cinnamon`, `--stellaris-cosmic`)
   Après le partitionnement/montage (toujours confirmé manuellement par sécurité), déploie automatiquement une station complète : noyau `linux-cachyos`, pilotes GPU auto-détectés, bureau préconfiguré, Gaming, KVM/Podman/Cockpit, réseau/UFW et bootloader UEFI.
   Un journal complet est conservé dans `/var/log/archx-stellaris-<de>-install.log`.
3. **Post-Installation & Maintenance** (`sudo archx --post`)
   Menu modulaire indépendant pour configurer ou maintenir une installation existante : Pacman/Multilib, GPU (NVIDIA Open / Legacy 580xx AUR / Intel / AMD), PipeWire, bureaux, services, TUXEDO, CachyOS, Virtualisation/Podman/Cockpit, applications, AUR (`yay`), **Secure Boot UEFI (`sbctl`)**, **CachyOS EAC Linux v2 (`linux-cachyos-eac`)** et diagnostic `--check`.

---

## Comparatif des 4 profils Full-Auto (Wayland)

| Critère | GNOME | KDE Plasma 6 | Cinnamon *(Wayland only)* | COSMIC |
| :--- | :--- | :--- | :--- | :--- |
| **Commande directe** | `--stellaris-gnome` | `--stellaris-plasma` | `--stellaris-cinnamon` | `--stellaris-cosmic` |
| **Gestionnaire de connexion** | GDM (Wayland) | **Plasma Login Manager** (`plasmalogin.service`) | GDM (Wayland, X11 masqué via hook Pacman) | `cosmic-greeter` |
| **Thème sombre** | `adw-gtk3-dark` + `prefer-dark` | `BreezeDark` + `Breeze-Dark` GTK | `adw-gtk3-dark` + `Papirus-Dark` | COSMIC Dark + `adw-gtk3-dark` |
| **Gestionnaire Proton** | **ProtonPlus** (GTK4) | **ProtonUp-Qt** (Qt6) | **ProtonPlus** (GTK4) | **ProtonUp-Qt** (Qt6) |
| **Moniteur système** | **Resources** *(Flatpak GTK4)* | **`plasma-systemmonitor`** *(natif Qt6)* | **Resources** *(Flatpak GTK4)* | `cosmic-monitor` *(natif Rust)* |
| **Permissions Flatpak** | **Flatseal** *(Flatpak GTK)* | **`flatpak-kcm`** *(natif Configuration Plasma)* | **Flatseal** *(Flatpak GTK)* | **Flatseal** *(Flatpak)* |
| **Virtualisation GUI** | `virt-manager` + **`gnome-boxes`** | `virt-manager` | `virt-manager` + **`gnome-boxes`** | `virt-manager` |
| **Distrobox GUI** | DistroShelf + BoxBuddy | **Kontainer** *(Qt6)* + DistroShelf + BoxBuddy | DistroShelf + BoxBuddy | DistroShelf + BoxBuddy |
| **Flatpaks communs** | Bottles, Flatsweep, SSH Pilot, Dissent, LocalSend | Bottles, Flatsweep, SSH Pilot, Dissent, LocalSend | Bottles, Flatsweep, SSH Pilot, Dissent, LocalSend | Bottles, Flatsweep, SSH Pilot, Dissent, LocalSend |

> *Sur GNOME, Dash to Dock (tous écrans, position Bas, intellihide, opacité dynamique), AppIndicator, Extension Manager, GNOME Text Editor (`Cobalt`), `papers` (PDF GTK4) et les réglages UX (batterie %, boutons de fenêtre, touchpad, veille) sont préconfigurés automatiquement.*

---

## Stockage, Btrfs & Bootloaders UEFI

- **100 % UEFI / GPT** : vérification stricte de `/sys/firmware/efi/efivars`, exclusion automatique de la clé USB Live, sélection restreinte aux partitions (`part`/`crypt`), conservation possible d'une ESP existante (Dual-Boot) ou d'un `/home` séparé, support **Ext4, XFS, F2FS, Btrfs et LUKS**.
- **Priorisation UEFI automatique (`BootOrder` + `BootNext` + fallback `\EFI\BOOT\BOOTX64.EFI`)** : place automatiquement le nouveau bootloader en position #1 dans la NVRAM UEFI (`efibootmgr`, en ciblant le `PARTUUID` exact de l'ESP installée) tout en conservant Windows et les autres entrées juste derrière (pilotable via `PRESET_SET_EFI_DEFAULT="1"` ou interactivement). Sur une ESP Linux dédiée (sans dossier `EFI/Microsoft` ni `EFI/Apple`), déploie également le bootloader en `\EFI\BOOT\BOOTX64.EFI` (avec thème/config rEFInd synchronisés via hook Pacman) afin que les BIOS réinitialisant `BootOrder` redémarrent toujours sur Arch une fois le disque Linux mis en #1.
- **Btrfs — Mode Standard vs Mode Lab** :
  - **Mode Standard (`compress=zstd:1`)** : sous-volumes `@`, `@home`, `@snapshots`, `@var_log`, `@pkg` *(optionnellement sans `@snapshots`)*.
  - **Mode Lab (`nodatacow` / `nodatasum`)** : aucun snapshot proposé ni configuré (`@`, `@home`, `@var_log`, `@pkg` uniquement).
- **Snapper strictement optionnel** : jamais imposé ; configuré automatiquement uniquement si Btrfs `@snapshots` est actif, **sans** `nodatacow`/`nodatasum`, et avec un bootloader compatible snapshots (**GRUB** ou **Limine**).

| Bootloader UEFI | Dual-Boot / Multi-OS | Snapshots Btrfs au boot | Spécificités dans `archx` |
| :--- | :--- | :--- | :--- |
| **rEFInd** *(défaut Stellaris)* | Auto-détection multi-OS | Non | `refind.conf` optimisé (3 s, `resolution max`), thème OLED `refind-theme-oled-me`, icône `os_arch.png` + 2 hooks Pacman auto + sous-entrée **« Nomade / Batterie »** (`NVreg_DynamicPowerManagement=0x02`) |
| **GRUB EFI** | `os-prober` activé | **Oui** (`grub-btrfs`) | Compatible LUKS + entrée Fallback |
| **Limine EFI** | Manuel | **Oui** (`limine-snapper-sync`) | Syntaxe moderne v8–v10+ (`path: boot():/...`), marqueur `//Snapshots` |
| **systemd-boot** | Manuel / Windows auto | Non | Léger et minimaliste, entrée Fallback verbeuse dédiée |

---

## Presets & déploiement multi-machines

Copiez [`archx-preset.conf.example`](./archx-preset.conf.example) en `archx-preset.conf` (profil unique) ou créez un dossier `presets/*.conf` (un fichier par machine — tous les `.conf` personnels sont ignorés par `.gitignore`) avant de lancer `./build-iso.sh`.

```bash
# Exemple d'utilisation explicite
./archx --stellaris-plasma --preset /chemin/mon-preset.conf
```

Variables principales :
- `PRESET_HOSTNAME`, `PRESET_USER`, `PRESET_USER_NOPASSWD`, `PRESET_BOOTLOADER`, `PRESET_SET_EFI_DEFAULT` (`1` = passe le nouveau bootloader en #1 UEFI NVRAM)
- `PRESET_AUTOLOGIN` (`1`/`0`) et `PRESET_UNLOCK_KEYRING` (`1`/`0`)
- `PRESET_SKIP_PROMPTS="1"` pour sauter les écrans déjà renseignés
- **`PRESET_USER_PASS_HASH` / `PRESET_ROOT_PASS_HASH`** *(recommandé)* : mots de passe hashés SHA-512 (`mkpasswd -m sha-512` ou `openssl passwd -6`, entre quotes simples `'...'`, appliqués via `chpasswd -e`) — évite tout mot de passe en clair sur la clé USB.

> **Sécurité** : le partitionnement et le formatage du disque exigent **toujours** une confirmation manuelle, même avec `PRESET_SKIP_PROMPTS="1"`.

---

## Guide Gaming : `archx-game` (Steam, Lutris, Heroic)

Installé automatiquement dans `/usr/local/bin/archx-game`, ce wrapper unifié évite de retenir et empiler des dizaines de variables d'environnement dans **Steam** (*Propriétés du jeu → Options de lancement*), **Lutris** ou **Heroic**.

### Ce que `archx-game %command%` active automatiquement par défaut
- **Wayland natif Proton** : `PROTON_ENABLE_WAYLAND=1` (latence réduite, gestion propre du 300 Hz / HiDPI).
- **Mise à jour auto des DLL DLSS / NGX** : `PROTON_ENABLE_NGX_UPDATER=1`.
- **Déchargement GPU hybride automatique** : enveloppe avec `prime-run` uniquement si plusieurs GPU sont détectés (`/dev/dri/renderD*` > 1).
- **GameMode + profil CPU/Ventilation** : enveloppe avec `gamemoderun`, ce qui déclenche `/usr/local/bin/archx-gamemode-hook` → bascule automatique du scheduler **`scx_lavd` (gaming)** + profil TUXEDO Control Center **`Custom-Perf`** *(puis retour automatique sur `scx_bpfland` + profil secteur/batterie à la fermeture du jeu)*.

### Toutes les options disponibles

| Option | Effet technique | Quand l'utiliser |
| :--- | :--- | :--- |
| *(aucune)* | Wayland + NGX updater + `prime-run` auto + `gamemoderun` (`scx_lavd` + `Custom-Perf`) | **90 % des jeux modernes** |
| `--dlss4` | `PROTON_DLSS_UPGRADE=1` + `DXVK_NVAPI_DRS_SETTINGS` *(force le dernier modèle Transformer DLSS 4 / Preset K pour SR & RR)* | Jeux compatibles DLSS sur RTX (surtout RTX 40/50) |
| `--smooth` | `NVPRESENT_ENABLE_SMOOTH_MOTION=1` | Active **NVIDIA Smooth Motion** (génération de trames au niveau pilote sur RTX 40/50 pour les jeux sans Frame Gen natif) |
| `--hdr` | `PROTON_ENABLE_HDR=1` + `DXVK_HDR=1` | Jeux HDR sur dalle HDR / Mini-LED Wayland |
| `--fps <N>` | `DXVK_FRAME_RATE=<N>` + `VKD3D_FRAME_RATE=<N>` | Limite proprement les FPS (ex. `--fps 295` pour rester dans la plage VRR d'une dalle 300 Hz, ou `--fps 144` pour limiter chauffe/bruit) |
| `--hud` | Enveloppe avec `mangohud` | Afficher l'overlay FPS / frametime / températures à la demande |
| `--no-ntsync` | `PROTON_NO_NTSYNC=1` | Dépannage si un ancien jeu bloque avec `ntsync` *(actif par défaut dans `proton-cachyos`)* |
| `--x11` | Désactive `PROTON_ENABLE_WAYLAND` *(fallback XWayland)* | Si un jeu ou un launcher tiers a un souci de souris / curseur / plein écran sous Wayland |
| `--no-prime` | Ne rajoute pas `prime-run` | Utile si le PC est en mode dGPU-only (MUX Switch) ou si vous voulez forcer l'iGPU |
| `--no-gamemode` | Ne rajoute pas `gamemoderun` | Pour tester sans basculer `scx_lavd` ni le profil `Custom-Perf` |
| `-h` / `--help` | Affiche l'aide complète directement dans le terminal | Pense-bête rapide : `archx-game --help` |

### Exemples prêts à copier-coller dans Steam

```bash
# 1. Usage standard recommandé (Wayland + GameMode + scx_lavd + Custom-Perf + PRIME)
archx-game %command%

# 2. Combo RTX 5090M / Mini-LED 300 Hz (DLSS 4 Transformer + Smooth Motion + HDR + cap VRR 295 FPS)
archx-game --dlss4 --smooth --hdr --fps 295 %command%

# 3. Jeu compétitif / contrôle températures (cap 144 FPS + overlay MangoHud)
archx-game --fps 144 --hud %command%

# 4. Dépannage vieux jeu récalcitrant (XWayland + sans NTSYNC)
archx-game --x11 --no-ntsync %command%
```

> **Astuce Heroic / Lutris** : dans Heroic (*Paramètres du jeu → Avancé → Commande wrapper*), renseignez simplement `/usr/local/bin/archx-game` et ajoutez vos arguments (ex. `--dlss4 --hdr --fps 295`) dans le champ d'arguments du wrapper.

---

## Détails techniques

<details>
<summary><strong>1. Priorité des dépôts CachyOS & provenance des pilotes (GPU / TUXEDO)</strong></summary>

Les dépôts CachyOS (`x86_64_v3` ou `x86_64_v4` auto-détecté, `SigLevel = PackageRequired`) sont placés **avant** `[core]`, `[extra]` et `[multilib]` dans `/etc/pacman.conf` :

```ini
1. [cachyos-v3] / [cachyos-v4]       # Paquets recompilés optimisés CPU
2. [cachyos-core-v3] / [cachyos-core-v4]
3. [cachyos-extra-v3] / [cachyos-extra-v4]
4. [cachyos]                         # Noyau, outils GUI & stack gaming CachyOS
5. [core] / [extra] / [multilib]     # Arch Linux officiel + 32-bit
```

Conséquence directe : les paquets patchés et recompilés par CachyOS — notamment **`mutter`** *(correctifs Wayland / tearing)*, **`mesa`**, **`linux-cachyos`**, **`nvidia-utils`**, **`zlib-ng-compat`**, **`heroic-games-launcher`**, **`cachyos-packageinstaller`**, **`cachy-update`** et **`gnome-shell-extension-dash-to-dock`** — sont installés **en priorité depuis les dépôts CachyOS**. Les remplacements amont (`zlib` → `zlib-ng-compat`, `lib32-zlib` → `lib32-zlib-ng-compat`) et `cachy-update` sont appliqués automatiquement.

| Composant | Paquets | Configuration |
| :--- | :--- | :--- |
| **Noyau & DKMS** | `linux-cachyos`, `linux-cachyos-headers`, `dkms`, `cachyos-settings` | En-têtes + DKMS prêts pour modules hors-arbre |
| **NVIDIA (Turing+)** | `linux-cachyos-nvidia-open` *(ou `nvidia-open` / `nvidia-open-dkms`)*, `nvidia-utils`, `lib32-nvidia-utils`, `nvidia-prime`, `libva-nvidia-driver`, `opencl-nvidia`, `cuda` | `/etc/modprobe.d/nvidia.conf` (`modeset=1 fbdev=1`), `nvidia-suspend`/`hibernate`/`resume`/`powerd`, `NVD_BACKEND=direct` (VA-API), `ELECTRON_OZONE_PLATFORM_HINT=auto` (Wayland natif), cache shaders illimité *(legacy GTX 900/1000 via `nvidia-580xx-dkms` AUR en post-install)* |
| **Intel / AMD (auto)** | **Intel** : `mesa`, `intel-media-driver`, `vulkan-intel`, `intel-compute-runtime`, `vpl-gpu-rt` — **AMD** : `mesa`, `vulkan-radeon` | Auto-détection `lspci` + microcode `intel-ucode` / `amd-ucode` |
| **TUXEDO Stellaris** | `tuxedo-drivers-dkms`, `tuxedo-control-center-bin` | Masquage des services concurrents (`power-profiles-daemon`, `tuned`, `tlp`), activation `tccd`, patch 1er boot (`Reduced capacity ~90%`, rétroéclairage clavier OS, profil gaming **`Custom-Perf`** cloné dynamiquement depuis `__profile_max_performance__` avec `useMaxPerfGov=true` + ventilateurs `Freezy 45-90%`, lanceur tray déterministe `archx-tcc-tray` synchronisé sur D-Bus) |

</details>

<details>
<summary><strong>2. Paramètres noyau Perf/Lab, ZRAM, Sysctl, Initramfs, Réseau & Secure Boot</strong></summary>

- **Paramètres noyau** *(d'office en Full-Auto, en option en mode Guidé — entrée Fallback toujours verbeuse)* :
  `quiet splash loglevel=0 rd.udev.log_level=0 systemd.show_status=false vt.global_cursor_default=0 nowatchdog nmi_watchdog=0 zswap.enabled=0 mitigations=off ibt=off split_lock_detect=off rcutree.enable_rcu_lazy=1 pcie_aspm=off nvme_core.default_ps_max_latency_us=0 nvidia.NVreg_DynamicPowerManagement=0x00 nvidia-drm.modeset=1 nvidia-drm.fbdev=1` *(options NVIDIA retirées automatiquement sans GPU NVIDIA)*.
- **ZRAM (`lz4`)** : `zram-generator` (`zram-size = ram`, `lz4`, `swap-priority = 100`) + `vm.swappiness = 180`, `vm.page-cluster = 0`.
- **I/O, CPU & Thermique** : udev `adios` sur NVMe/SSD (`bfq` sur HDD), `fstrim.timer`, `thermald` (Intel Dynamic Tuning auto-activé sur CPU Intel), `scx_loader.service` (`/etc/scx_loader/config.toml` sur `scx_bpfland` Auto + règle Polkit `wheel` pour bascule automatique vers **`scx_lavd`** en jeu via GameMode), `ananicy-cpp` + règles CachyOS, `earlyoom` (anti-freeze, avec masquage propre de `systemd-oomd`).
- **Initramfs & Plymouth** : `mkinitcpio` v40+ (`base systemd autodetect microcode modconf kms keyboard sd-vconsole plymouth block [sd-encrypt] filesystems fsck`), compression `lz4 -1`, thème Plymouth `spinner`.
- **Réseau & Sécurité** : NetworkManager + backend `iwd` + `WIRELESS_REGDOM="FR"` + `wifi.powersave = 2` (latence stable), cache DNS local `dnsmasq` sur `127.0.0.1` (`1.1.1.1`/`9.9.9.9`, `except-interface=virbr0`), TCP `BBR` + `fq` + buffers fibre 16 Mo & `tcp_mtu_probing`, IPv6 réseau désactivé via sysctl (`lo=0` préservé pour Podman/Cockpit/libvirt), pare-feu **UFW** (`deny incoming`, ports mDNS, KDEConnect/GSConnect, LocalSend, Cockpit `9090/tcp` et bridge `virbr0`).
- **Maintenance, Boot & Builds AUR** : `makepkg.conf` optimisé (`MAKEFLAGS="-j$(nproc)"`, `PKGEXT='.pkg.tar'` sans recompression locale & `!debug` → builds AUR 3x–5x plus rapides), `DefaultTimeoutStopSec=10s` (extinction jamais bloquée 90 s), `NetworkManager-wait-online.service` désactivé (boot plus rapide), `journald` plafonné à `200M`, `paccache.timer` affiné (`-rk2` + `-ruk0` + purge `download-*`) + commande **`archx-clean`** (nettoyage complet Pacman/AUR/orphelins/Flatpak), `btrfs-scrub@-.timer` mensuel *(uniquement hors Mode Lab `nodatasum`)*, `smartd` + `nvme-cli` + `fwupd`, détection des fichiers `.pacnew`/`.pacsave` dans `archx --check`.
- **Secure Boot UEFI (`sbctl`) & EAC Linux v2** : optionnels depuis `archx --post` (vérification Setup Mode, `create-keys`, `enroll-keys --microsoft`, signature auto + hook Pacman sans toucher à la signature officielle EAC, et installation optionnelle de `linux-cachyos-eac` piloté via `eac-setup` / `sudo eac-setup boot`).

</details>

<details>
<summary><strong>3. Stack Gaming CachyOS & Audio/Multimédia</strong></summary>

- **Gaming** : `cachyos-gaming-meta`, `cachyos-gaming-applications`, `wine-cachyos`, `proton-cachyos-native`, `proton-cachyos-slr`, `umu-launcher`, `steam` (+ `steam_dev.cfg` Download Booster), `lutris`, `heroic-games-launcher`, `Bottles` (Flatpak), `lsfg-vk` (Lossless Scaling Vulkan — d'office en Full-Auto, en option en manuel), `xpadneo-dkms`, `gamescope`, `gamemode` (`/etc/gamemode.ini` → `/usr/local/bin/archx-gamemode-hook` : bascule auto **`scx_lavd` + profil TCC `Custom-Perf`** + notification bureau, compatible tous bureaux), `mangohud`, `goverlay`, module `ntsync`, limites `99-gaming.conf` et cache shaders NVIDIA illimité (`__GL_SHADER_DISK_CACHE_SIZE=1000000000000`).
- **Wrapper de lancement `archx-game`** (`/usr/local/bin/archx-game`) : voir le [Guide Gaming : `archx-game`](#guide-gaming--archx-game-steam-lutris-heroic) ci-dessus (`--dlss4`, `--smooth`, `--hdr`, `--fps <N>`, `--hud`, `--no-ntsync`, `--x11`, `--no-prime`, `--no-gamemode`).
- **Outils GUI CachyOS** : `cachyos-packageinstaller` (+ `paru`, `fuse2`, `fuse3`, `squashfuse`), `cachy-update`, `cachyos-kernel-manager`, `cachyos-sysctl-manager`, `cachyos-hello`, `scx-manager`.
- **Audio, Navigateurs Wayland & Polices** : PipeWire complet (`pipewire-pulse`, `pipewire-alsa`, `pipewire-jack`, `wireplumber`, horloge multi-fréquences `44.1-96 kHz` & `min-quantum=256` dans `10-archx-audio.conf`), **EasyEffects** (`lsp-plugins`, `rnnoise` anti-bruit micro) + **Bluetooth LDAC HQ** (`51-archx-bluez-hq.conf`), flags Wayland natifs (`--ozone-platform-hint=auto`) préconfigurés pour Chrome & Vivaldi (`~/.config/*-flags.conf`), codecs FFmpeg/GStreamer/AV1/x264/x265, polices complètes (`adwaita-fonts`, Noto + CJK + Emoji, Fira Code, JetBrains Mono, Liberation, DejaVu, Roboto, Ubuntu).

</details>

<details>
<summary><strong>4. Virtualisation KVM, VMware, Podman CDI & Cockpit</strong></summary>

- **QEMU / KVM + Libvirt** : `qemu-full`, `libvirt`, `virt-manager`, `virt-viewer`, `virtiofsd` (partage dossiers hôte ↔ VM à vitesse native), `edk2-ovmf`, `swtpm` (TPM 2.0), `libguestfs`, `iptables` (backend nft), `nftables`, bridge NAT `virbr0` garanti (`default.xml` + `archx-libvirt-net.service`), `net.ipv4.ip_forward = 1`, attribut Btrfs **NoCOW (`chattr +C`)** appliqué automatiquement sur `/var/lib/libvirt/images`.
- **VMware Workstation** : `vmware-keymaps`, `vmware-workstation`, `dkms` + services réseau & USB activés.
- **Podman (sans Docker) + NVIDIA CDI** : `podman`, `podman-compose`, `buildah`, `skopeo`, `toolbox`, `distrobox`, `netavark`, `aardvark-dns`, `nvidia-container-toolkit`, `subuid`/`subgid` rootless, `/etc/cdi/nvidia.yaml` généré au 1er boot + hook Pacman (`--device nvidia.com/gpu=all`).
- **Lab IA Locale (option Post-Install)** : déploiement en 1 clic de **Ollama** (`127.0.0.1:11434`) + **Open WebUI** (`127.0.0.1:3000`) via **Podman Quadlets rootless** (`~/.config/containers/systemd/*.container`) avec passthrough GPU `AddDevice=nvidia.com/gpu=all`.
- **Cockpit Web UI** : `cockpit`, `cockpit-machines`, `cockpit-podman`, `cockpit-storaged`, `cockpit-pacman`, `cockpit-packagekit` sur `https://localhost:9090`.

</details>

---

## Architecture du dépôt

```text
archx                            # Point d'entrée unique (Live ISO, Post-Install, --check, --update, --preset)
archx-preset.conf.example        # Modèle de preset générique (supporte mots de passe hashés SHA-512)
build-iso.sh                     # Constructeur d'ISO Live 100 % UEFI (mkarchiso, ZSTD, autostart tty1)
assets/refind/                   # refind.conf optimisé + thème OLED (refind-theme-oled-me) + os_arch.png
.github/workflows/               # CI : lint Bash/LF/ShellCheck + audit hebdomadaire des paquets Arch/CachyOS
lib/
├── i18n.sh                      # Interface bilingue intégrée (FR par défaut + EN)
├── common.sh                    # Socle partagé (pré-vol, CachyOS, tweaks, Snapper, Flatpak, sbctl, --update, --check)
├── disk.sh                      # Partitionnement 100 % GPT/UEFI, exclusion clé Live, Dual-Boot, Btrfs/Ext4/XFS/F2FS/LUKS
├── bootloaders.sh               # GRUB EFI, rEFInd (+ thème OLED & hooks), Limine v8–v10+, systemd-boot
├── base.sh                      # Installation guidée / semi-auto (CLI minimal ou transition Post-Install)
├── postinstall.sh               # Menu Post-Installation, Maintenance, Secure Boot & Diagnostic
└── stellaris.sh                 # Profils Full-Auto Wayland (GNOME, Plasma 6, Cinnamon, COSMIC) + Presets
```

---

## Licence & Crédits

- Inspiré à l'origine de l'ergonomie `dialog` d'`archfi` / `archdi` de [MatMoul](https://github.com/MatMoul).
- Distribué sous licence **GPLv3** ([LICENSE](./LICENSE)).
