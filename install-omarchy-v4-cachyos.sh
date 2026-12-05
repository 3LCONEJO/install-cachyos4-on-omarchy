#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Instalador seguro de Omarchy v4.x para CachyOS (CLI / Sin escritorio previo)
# Basado en el flujo verificado del Issue #74 (mroboff/omarchy-on-cachyos)
# ==============================================================================

if [[ $EUID -eq 0 ]]; then
  echo "No ejecutes este script como root. Lánzalo con tu usuario normal (usará sudo)."
  exit 1
fi

echo "==> [1/7] Blindando mkinitcpio, Limine y pacman.conf antes de instalar..."

# 1a. Preservar los HOOKS actuales de CachyOS (incluyendo sd-encrypt y sd-btrfs-overlayfs)
CURRENT_HOOKS=$(
  HOOKS=()
  # shellcheck disable=SC1091
  source /etc/mkinitcpio.conf
  for f in /etc/mkinitcpio.conf.d/*.conf; do
    [[ -f "$f" ]] && [[ "$(basename "$f")" != "zz-cachyos-restore-hooks.conf" ]] && source "$f" >/dev/null 2>&1 || true
  done
  echo "${HOOKS[*]}"
)

sudo mkdir -p /etc/mkinitcpio.conf.d
printf 'HOOKS=(%s)\n' "$CURRENT_HOOKS" | sudo tee /etc/mkinitcpio.conf.d/zz-cachyos-restore-hooks.conf >/dev/null

# 1b. Si el sistema usa Limine, fijar TARGET_OS_NAME y desactivar UKI forzado
if sudo test -f /boot/limine.conf || command -v limine-mkinitcpio >/dev/null 2>&1; then
  sudo tee /etc/default/limine >/dev/null <<'EOF'
TARGET_OS_NAME="CachyOS"
ENABLE_UKI=no
BOOT_ORDER="*, *lts, *fallback, Snapshots"
EOF
fi

# 1c. Evitar que omarchy-settings extraiga drop-ins destructivos de mkinitcpio/limine
if ! grep -q 'etc/mkinitcpio.conf.d/\*omarchy\*' /etc/pacman.conf; then
  sudo sed -i '/^\[options\]/a NoExtract = etc/mkinitcpio.conf.d/*omarchy* etc/limine-entry-tool.d/*omarchy*' /etc/pacman.conf
fi

# 1d. Agregar repositorio [omarchy] si no existe
if ! grep -q '^\[omarchy\]' /etc/pacman.conf; then
  sudo tee -a /etc/pacman.conf >/dev/null <<'EOF'

[omarchy]
SigLevel = Optional TrustAll
Server = https://pkgs.omarchy.org/$arch
EOF
fi

echo "==> [2/7] Instalando paquetes núcleo de Omarchy v4..."
sudo pacman -Syu --needed --noconfirm omarchy omarchy-settings omarchy-nvim

echo "==> [3/7] Instalando paquetes del entorno gráfico (filtrando conflictos con CachyOS)..."
# Excluimos:
# - comentarios (#) y líneas vacías
# - nvim (omarchy-nvim ya usa neovim oficial de Arch/CachyOS)
# - quickshell-git (entra en conflicto con quickshell requerido por omarchy)
# - tldr (entra en conflicto con tealdeer requerido por cachyos-fish-config)
mapfile -t BASE_PKGS < <(grep -Ev '^\s*(#|$)|^(nvim|quickshell-git|tldr)$' /usr/share/omarchy/install/omarchy-base.packages)

# Nota: No usamos --noconfirm aquí para que pacman permita reemplazar
# noto-fonts-cjk -> noto-fonts-cjk-vf y power-profiles-daemon -> omarchy-power-profiles-daemon
sudo pacman -S --needed "${BASE_PKGS[@]}"

echo "==> [4/7] Instalando y habilitando servicios base (Red, Audio, Bluetooth)..."
sudo pacman -S --needed networkmanager iwd pipewire pipewire-alsa pipewire-pulse pipewire-jack wireplumber bluez bluez-utils
sudo systemctl enable --now iwd NetworkManager bluetooth

echo "==> [5/7] Copiando configuración base (/etc/skel) y aprovisionando usuario ($USER)..."
# No usamos omarchy-reinstall-configs porque invoca omarchy-refresh-limine y sobreescribe limine.conf
cp -af /etc/skel/. ~/
/usr/share/omarchy/bin/omarchy-provision-user --force

echo "==> [6/7] Configurando gestor de inicio de sesión gráfico (greetd)..."
sudo /usr/share/omarchy/bin/omarchy-system-login --reset
sudo systemctl enable greetd.service

echo "==> [7/7] Regenerando initramfs y actualizando gestor de arranque..."
if command -v limine-mkinitcpio >/dev/null 2>&1; then
  sudo limine-mkinitcpio
else
  sudo mkinitcpio -P
fi

echo ""
echo " Instalación de Omarchy v4 completada de forma segura."
echo "   Verifica que no haya errores arriba y ejecuta: sudo reboot"
