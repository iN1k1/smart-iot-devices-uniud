#!/usr/bin/env bash
# pi-cleanup.sh — free space on a Raspberry Pi running headless (no desktop).
# Usage:  sudo bash pi-cleanup.sh          (asks before risky steps)
#         sudo bash pi-cleanup.sh -y       (no questions, does everything)

set -u

if [[ $EUID -ne 0 ]]; then
  echo "Run as root: sudo bash $0" >&2
  exit 1
fi

AUTO=0
[[ "${1:-}" == "-y" ]] && AUTO=1
REAL_USER="${SUDO_USER:-pi}"
REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6)"

ask() {
  [[ $AUTO -eq 1 ]] && return 0
  read -r -p "$1 [y/N] " r
  [[ "$r" =~ ^[Yy]$ ]]
}

step() { echo; echo "==> $*"; }

used_kb() { df --output=used / | tail -1 | tr -d ' '; }
BEFORE=$(used_kb)

step "Disk usage before"
df -h /

# 1. Boot to console instead of desktop
step "Setting boot target to console (multi-user)"
systemctl set-default multi-user.target

# 2. Remove desktop and bundled GUI apps
GUI_PKGS=(
  'x11-*' 'xserver-*' 'lxde*' 'lxqt*' 'lxpanel*' 'pcmanfm*' 'openbox*'
  'raspberrypi-ui-mods' 'rpd-*' 'pi-greeter' 'lightdm*' 'wayfire*' 'labwc*'
  'chromium*' 'firefox*' 'libreoffice*' 'wolfram-engine' 'scratch*'
  'sonic-pi' 'thonny' 'geany*' 'vlc*' 'realvnc*' 'gnome-*' 'gtk2-engines*'
  'qt5-*' 'qpdfview*' 'mousepad' 'galculator' 'claws-mail*' 'minecraft-pi'
)
# Keep only patterns that match installed packages
TO_PURGE=()
for p in "${GUI_PKGS[@]}"; do
  if dpkg -l "$p" 2>/dev/null | grep -q '^ii'; then
    TO_PURGE+=("$p")
  fi
done

if [[ ${#TO_PURGE[@]} -gt 0 ]]; then
  step "Desktop/GUI packages found"
  echo "Simulating removal so you can review it:"
  apt-get -s purge "${TO_PURGE[@]}" 2>/dev/null | grep '^Purg' | awk '{print "   " $2}'
  if ask "Purge these packages?"; then
    DEBIAN_FRONTEND=noninteractive apt-get purge -y "${TO_PURGE[@]}"
  else
    echo "Skipped GUI removal."
  fi
else
  step "No desktop packages installed — skipping"
fi

# 3. Package cleanup
step "Removing unused packages and apt cache"
DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y
apt-get clean

# Remove leftover config of already-removed packages
RC=$(dpkg -l | awk '/^rc/ {print $2}')
[[ -n "$RC" ]] && dpkg --purge $RC

# 4. Logs
step "Shrinking logs"
journalctl --vacuum-size=50M
find /var/log -type f \( -name "*.gz" -o -name "*.[0-9]" -o -name "*.old" \) -delete
# Truncate (not delete) large active logs
find /var/log -type f -size +20M -exec truncate -s 0 {} \;

# Cap journal size permanently
if grep -qE '^#?SystemMaxUse=' /etc/systemd/journald.conf; then
  sed -i 's/^#\?SystemMaxUse=.*/SystemMaxUse=50M/' /etc/systemd/journald.conf
else
  echo "SystemMaxUse=50M" >> /etc/systemd/journald.conf
fi
systemctl restart systemd-journald

# 5. Caches and temp files
step "Clearing caches and temp files"
rm -rf /root/.cache/* "$REAL_HOME/.cache/"* 2>/dev/null
rm -rf /var/tmp/* /tmp/* 2>/dev/null
rm -f "$REAL_HOME/.xsession-errors"* 2>/dev/null
command -v pip  >/dev/null && pip cache purge  2>/dev/null
command -v pip3 >/dev/null && pip3 cache purge 2>/dev/null
command -v npm  >/dev/null && sudo -u "$REAL_USER" npm cache clean --force 2>/dev/null
# Thumbnail and trash folders
rm -rf "$REAL_HOME/.local/share/Trash/"* "$REAL_HOME/.thumbnails" 2>/dev/null

# 6. Docker (optional)
if command -v docker >/dev/null; then
  step "Docker found"
  docker system df
  if ask "Remove ALL stopped containers, unused images, networks and volumes?"; then
    docker system prune -a --volumes -f
  fi
fi

# 7. Swap file
if [[ -f /etc/dphys-swapfile ]]; then
  step "Swap file"
  ls -lh /var/swap 2>/dev/null
  if ask "Shrink swap to 100 MB?"; then
    dphys-swapfile swapoff
    sed -i 's/^#\?CONF_SWAPSIZE=.*/CONF_SWAPSIZE=100/' /etc/dphys-swapfile
    dphys-swapfile setup
    dphys-swapfile swapon
  fi
fi

# 8. Report
AFTER=$(used_kb)
FREED=$(( (BEFORE - AFTER) / 1024 ))
step "Done. Freed about ${FREED} MB"
df -h /

echo
echo "Largest remaining files (>100 MB):"
find / -xdev -type f -size +100M -exec ls -lh {} \; 2>/dev/null | awk '{print "   " $5 "  " $9}'

# Check filesystem expansion
ROOT_DEV=$(findmnt -n -o SOURCE /)
DISK=/dev/$(lsblk -no pkname "$ROOT_DEV" 2>/dev/null)
if [[ -b "$DISK" ]]; then
  DISK_SZ=$(lsblk -bno SIZE "$DISK" | head -1)
  PART_SZ=$(lsblk -bno SIZE "$ROOT_DEV")
  if (( DISK_SZ - PART_SZ > 1073741824 )); then
    echo
    echo "NOTE: your root partition is >1 GB smaller than the card."
    echo "      Run: sudo raspi-config -> Advanced Options -> Expand Filesystem, then reboot."
  fi
fi

echo
echo "Reboot recommended: sudo reboot"
