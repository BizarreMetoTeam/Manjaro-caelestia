#!/usr/bin/env bash
# =============================================================================
#  Manjaro-caelestia — легкий перехід з Manjaro на Hyprland + Caelestia shell
#  https://github.com/BizarreMetoTeam/Manjaro-caelestia
#
#  Використання:
#    ./install.sh            — встановлення (інтерактивне меню)
#    ./install.sh update     — оновити систему й dotfiles Caelestia
#    ./install.sh fix        — перезібрати quickshell/shell після оновлення Qt
#    ./install.sh doctor     — діагностика
#    ./install.sh rollback   — повернути попередні конфіги / DE
#
#  Прапорці:
#    --text      без whiptail, лише текстові запитання
#    --dry-run   нічого не змінювати, лише показати команди
#    -h, --help  довідка
# =============================================================================
set -uo pipefail   # без -e: помилки обробляються явно (must/|| die)

VERSION="0.2.0"
MIN_HYPRLAND="0.55.0"   # з 0.55 Hyprland читає hyprland.lua, а Caelestia вже на Lua

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/manjaro-caelestia"
STATE_FILE="$STATE_DIR/state.env"
BACKUP_ROOT="$HOME/manjaro-caelestia-backup"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
TS="$(date +%Y%m%d-%H%M%S)"
LOG_FILE="$STATE_DIR/log-$TS.txt"

USE_TUI=1
DRY_RUN=0
AUR=""

# Конфіги, які перезаписує `caelestia install` (усі компоненти, включно з опційними)
MANAGED_PATHS=(
  .config/hypr .config/caelestia .config/quickshell .config/uwsm
  .config/fish .config/foot .config/fastfetch .config/btop .config/micro
  .config/Thunar .config/starship.toml .config/spicetify .config/zed
  .config/Code/User/settings.json .config/Code/User/keybindings.json
  .config/VSCodium/User/settings.json .config/VSCodium/User/keybindings.json
  .config/code-flags.conf .config/codium-flags.conf
  .config/nvim/colors/caelestia.lua .config/nvim/lua/plugins/caelestia.lua
)

# --------------------------------------------------------------------------- #
#  Вивід і логування
# --------------------------------------------------------------------------- #
if [[ -t 1 ]]; then
  C_R=$'\e[31m' C_G=$'\e[32m' C_Y=$'\e[33m' C_B=$'\e[34m' C_M=$'\e[35m' C_0=$'\e[0m' C_BOLD=$'\e[1m'
else
  C_R="" C_G="" C_Y="" C_B="" C_M="" C_0="" C_BOLD=""
fi

_log()  { mkdir -p "$STATE_DIR"; printf '[%s] %s\n' "$(date +%T)" "$*" >>"$LOG_FILE"; }
info()  { printf '%s::%s %s\n' "$C_B" "$C_0" "$*"; _log "INFO  $*"; }
ok()    { printf '%s✓%s %s\n'  "$C_G" "$C_0" "$*"; _log "OK    $*"; }
warn()  { printf '%s!%s %s\n'  "$C_Y" "$C_0" "$*" >&2; _log "WARN  $*"; }
die()   { printf '%s✗ %s%s\n' "$C_R" "$*" "$C_0" >&2; _log "ERROR $*"; exit 1; }
step()  { printf '\n%s%s==> %s%s\n' "$C_BOLD" "$C_M" "$*" "$C_0"; _log "STEP  $*"; }


# Виконати команду (з урахуванням --dry-run). Інтерактивні команди не логуються в файл,
# щоб не ламати TUI pacman / caelestia.
run() {
  _log "RUN   $*"
  if (( DRY_RUN )); then printf '%s[dry-run]%s %s\n' "$C_Y" "$C_0" "$*"; return 0; fi
  "$@"
}
# Те саме, але зупиняє скрипт при помилці
must() { run "$@" || die "Команда завершилась з помилкою: $*
Лог: $LOG_FILE"; }

have() { command -v "$1" >/dev/null 2>&1; }
pkg_installed() { pacman -Qq "$1" >/dev/null 2>&1; }

state_set() {
  mkdir -p "$STATE_DIR"; touch "$STATE_FILE"
  sed -i "/^$1=/d" "$STATE_FILE"
  printf '%s=%q\n' "$1" "$2" >>"$STATE_FILE"
}
state_get() {
  [[ -f "$STATE_FILE" ]] || return 0
  ( set +u; # shellcheck disable=SC1090
    source "$STATE_FILE"; printf '%s' "${!1:-}" )
}

# --------------------------------------------------------------------------- #
#  UI: whiptail, якщо є; інакше — звичайний текст
# --------------------------------------------------------------------------- #
TITLE="Manjaro → Hyprland + Caelestia"

ui_msg() {
  if (( USE_TUI )); then whiptail --title "$TITLE" --msgbox "$1" 22 76
  else printf '\n%s\n\n' "$1"; read -rp "Enter — продовжити… " _ </dev/tty; fi
}

# ui_yesno "питання" [default: yes|no]
ui_yesno() {
  local def="${2:-yes}"
  if (( USE_TUI )); then
    local extra=(); [[ $def == no ]] && extra=(--defaultno)
    whiptail --title "$TITLE" "${extra[@]}" --yesno "$1" 18 76
  else
    local hint="[Т/н]"; [[ $def == no ]] && hint="[т/Н]"
    local a; read -rp "$1 $hint " a </dev/tty
    a="${a,,}"; [[ -z $a ]] && { [[ $def == yes ]]; return; }
    [[ $a =~ ^(т|y|так|yes)$ ]]
  fi
}

# ui_input "питання" "типове значення" → stdout
ui_input() {
  if (( USE_TUI )); then
    whiptail --title "$TITLE" --inputbox "$1" 12 76 "$2" 3>&1 1>&2 2>&3
  else
    local a; read -rp "$1 [$2]: " a </dev/tty; printf '%s' "${a:-$2}"
  fi
}

# ui_checklist "текст" tag "опис" ON|OFF ... → stdout: обрані теги через пробіл
ui_checklist() {
  local text="$1"; shift
  if (( USE_TUI )); then
    local n=$(( $# / 3 ))
    whiptail --title "$TITLE" --separate-output --checklist "$text" 24 86 "$n" "$@" 3>&1 1>&2 2>&3 | tr '\n' ' '
  else
    printf '\n%s\n' "$text" >&2
    local out=()
    while (( $# )); do
      local tag="$1" desc="$2" st="$3"; shift 3
      local def=yes; [[ $st == OFF ]] && def=no
      ui_yesno "  • $desc?" "$def" && out+=("$tag")
    done
    printf '%s ' "${out[@]}"
  fi
}

# --------------------------------------------------------------------------- #
#  Виявлення системи
# --------------------------------------------------------------------------- #
detect() {
  OS_NAME="$(. /etc/os-release 2>/dev/null; printf '%s' "${NAME:-unknown}")"
  BRANCH="$(pacman-mirrors -G 2>/dev/null || echo unknown)"
  GPU_INFO="$(lspci 2>/dev/null | grep -Ei 'vga|3d|display' | sed 's/^[^ ]* //' || true)"
  HAS_NVIDIA=0; grep -qi nvidia <<<"$GPU_INFO" && HAS_NVIDIA=1
  NVIDIA_DRIVER=0
  if pkg_installed nvidia-utils || grep -qE '^linux[0-9]+-nvidia' < <(pacman -Qq 2>/dev/null); then NVIDIA_DRIVER=1; fi
  DM=""
  if [[ -L /etc/systemd/system/display-manager.service ]]; then
    DM="$(basename "$(readlink -f /etc/systemd/system/display-manager.service)" .service)"
  fi
  DE="${XDG_CURRENT_DESKTOP:-—}"
  HAS_PULSE=0; pkg_installed pulseaudio && HAS_PULSE=1
  REPO_HYPR="$(pacman -Si hyprland 2>/dev/null | awk -F': ' '/^Version/{print $2; exit}')"
  REPO_HYPR="${REPO_HYPR:-немає в репозиторіях}"
  INST_HYPR="$(pacman -Q hyprland 2>/dev/null | awk '{print $2}')"
  for h in paru yay; do have "$h" && { AUR="$h"; break; }; done
  return 0
}

hypr_version_ok() {  # $1 = версія (з pkgrel), повертає 0 якщо >= MIN_HYPRLAND
  [[ -n "${1:-}" && "$1" != немає* ]] || return 1
  local r; r="$(vercmp "${1%-*}" "$MIN_HYPRLAND" 2>/dev/null)" || return 1
  [[ $r =~ ^-?[0-9]+$ ]] && (( r >= 0 ))
}

summary_text() {
  cat <<EOF
Система:        $OS_NAME
Гілка Manjaro:  $BRANCH
Поточне DE:     $DE
Дисплей-менеджер: ${DM:-не знайдено}
GPU:            ${GPU_INFO:-не визначено}
NVIDIA драйвер: $( ((HAS_NVIDIA)) && { ((NVIDIA_DRIVER)) && echo "встановлено" || echo "НЕ встановлено (nouveau)"; } || echo "—")
Аудіо:          $( ((HAS_PULSE)) && echo "PulseAudio (буде замінено на PipeWire)" || echo "PipeWire" )
Hyprland у репо: $REPO_HYPR (потрібно ≥ $MIN_HYPRLAND)
AUR-помічник:   ${AUR:-немає (буде встановлено paru)}
EOF
}

# --------------------------------------------------------------------------- #
#  Перевірки
# --------------------------------------------------------------------------- #
preflight() {
  step "Перевірка системи"
  (( EUID != 0 )) || die "Не запускайте від root. Запустіть як звичайний користувач — sudo спитають, коли треба."
  [[ "$(uname -m)" == x86_64 ]] || die "Підтримується лише x86_64."
  have pacman || die "pacman не знайдено — це не Manjaro/Arch."
  if ! grep -qi manjaro /etc/os-release 2>/dev/null; then
    warn "Схоже, це не Manjaro. На чистому Arch краще одразу: paru -S caelestia-cli && caelestia install"
    ui_yesno "Це не Manjaro. Все одно продовжити?" no || exit 0
  fi
  [[ -e /var/lib/pacman/db.lck ]] && die "pacman заблокований (/var/lib/pacman/db.lck). Закрийте Pamac/інший pacman і спробуйте ще раз."
  have pamac && pgrep -x pamac-manager >/dev/null && warn "Pamac відкритий — краще закрити його на час встановлення."

  local free_gb; free_gb=$(( $(df --output=avail -k / | tail -1) / 1024 / 1024 ))
  (( free_gb >= 8 )) || die "Замало місця на / : ${free_gb} ГБ (треба щонайменше 8 ГБ)."
  ok "Вільно на / : ${free_gb} ГБ"

  curl -fsI --max-time 10 https://aur.archlinux.org >/dev/null 2>&1 \
    || curl -fsI --max-time 10 https://github.com >/dev/null 2>&1 \
    || die "Немає інтернету (AUR/GitHub недоступні)."
  ok "Інтернет є"

  info "Потрібен sudo:"
  sudo -v || die "sudo не вдалося."
  # тримати sudo живим, поки працює скрипт
  ( while kill -0 $$ 2>/dev/null; do sudo -n true; sleep 50; done ) 2>/dev/null &

  if (( USE_TUI )) && ! have whiptail; then
    info "Встановлюю whiptail (libnewt) для меню…"
    if ! run sudo pacman -S --needed --noconfirm libnewt; then
      warn "Не вдалося — переходжу в текстовий режим."; USE_TUI=0
    fi
  fi

  info "Синхронізую бази пакетів…"
  must sudo pacman -Sy --noconfirm >/dev/null
}

# --------------------------------------------------------------------------- #
#  Кроки встановлення
# --------------------------------------------------------------------------- #
do_backup() {
  step "Резервна копія конфігів"
  local dir="$BACKUP_ROOT/$TS"; mkdir -p "$dir"
  local existing=()
  for p in "${MANAGED_PATHS[@]}"; do [[ -e "$HOME/$p" ]] && existing+=("$p"); done
  if (( ${#existing[@]} )); then
    must tar -czf "$dir/configs.tar.gz" -C "$HOME" "${existing[@]}"
    ok "Збережено ${#existing[@]} шляхів → $dir/configs.tar.gz"
  else
    ok "Конфігів, що будуть перезаписані, немає — копія порожня"
    : >"$dir/EMPTY"
  fi
  state_set BACKUP_DIR "$dir"
  WORK_DIR="$dir"
}

do_branch_unstable() {
  step "Перемикання Manjaro на гілку unstable"
  state_set PREV_BRANCH "$BRANCH"
  must sudo pacman-mirrors --api --set-branch unstable
  run sudo pacman-mirrors --fasttrack 5 || warn "fasttrack не спрацював — лишаю поточні дзеркала"
  BRANCH=unstable
}

do_system_update() {
  step "Повне оновлення системи"
  info "Якщо pacman спитає про заміну/конфлікт пакетів — зазвичай відповідайте 'y'."
  must sudo pacman -Syyu
}

do_pipewire() {
  step "Перехід з PulseAudio на PipeWire"
  if pacman -Si manjaro-pipewire >/dev/null 2>&1; then
    must sudo pacman -S --needed manjaro-pipewire pipewire-pulse wireplumber
  else
    must sudo pacman -S --needed pipewire pipewire-pulse pipewire-alsa wireplumber
  fi
  run systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service || true
}

do_aur_helper() {
  step "AUR-помічник"
  if [[ -n "$AUR" ]]; then ok "Використовую $AUR"; return; fi
  must sudo pacman -S --needed --noconfirm base-devel git
  for h in paru yay; do
    if pacman -Si "$h" >/dev/null 2>&1; then
      run sudo pacman -S --needed --noconfirm "$h" && { AUR="$h"; ok "Встановлено $h з репозиторію"; return; }
    fi
  done
  info "Збираю paru-bin з AUR…"
  local tmp; tmp="$(mktemp -d)"
  must git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$tmp/paru-bin"
  if (( DRY_RUN )); then run makepkg -si --noconfirm
  else ( cd "$tmp/paru-bin" && makepkg -si --noconfirm ) || die "Не вдалося зібрати paru-bin."; fi
  rm -rf "$tmp"
  AUR=paru
  (( DRY_RUN )) || have paru || die "Не вдалося встановити paru."
}

do_nvidia() {
  step "Налаштування NVIDIA для Wayland"
  if (( ! NVIDIA_DRIVER )); then
    info "Ставлю пропрієтарний драйвер через mhwd…"
    run sudo mhwd -a pci nonfree 0300 || warn "mhwd не зміг встановити драйвер — зробіть це вручну в Manjaro Settings Manager."
  fi
  run sudo pacman -S --needed --noconfirm egl-wayland libva-nvidia-driver || warn "Не всі пакети NVIDIA доступні — пропускаю."
  if (( DRY_RUN )); then
    run "write /etc/modprobe.d/nvidia-hyprland.conf"
  else
    printf 'options nvidia_drm modeset=1 fbdev=1\n' | sudo tee /etc/modprobe.d/nvidia-hyprland.conf >/dev/null
  fi
  run sudo mkinitcpio -P
  USER_LUA_BLOCK+=$'-- NVIDIA\nhl.env("LIBVA_DRIVER_NAME", "nvidia")\nhl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")\nhl.env("NVD_BACKEND", "direct")\n'
  state_set NVIDIA_CONF 1
}

do_greetd() {
  step "Встановлення greetd + tuigreet (екран входу)"
  must sudo pacman -S --needed --noconfirm greetd greetd-tuigreet
  local cmd="Hyprland"
  local f
  for f in /usr/share/wayland-sessions/hyprland.desktop /usr/share/wayland-sessions/hyprland-uwsm.desktop; do
    [[ -f $f ]] && { cmd="$(awk -F= '/^Exec=/{print $2; exit}' "$f")"; break; }
  done
  [[ -n $cmd ]] || cmd="Hyprland"
  [[ -f /etc/greetd/config.toml ]] && run sudo cp /etc/greetd/config.toml "/etc/greetd/config.toml.bak-$TS"
  if (( DRY_RUN )); then run "write /etc/greetd/config.toml (cmd: $cmd)"; else
    sudo tee /etc/greetd/config.toml >/dev/null <<EOF
[terminal]
vt = 1

[default_session]
command = "tuigreet --time --remember --remember-session --asterisks --cmd '$cmd'"
user = "greeter"
EOF
  fi
  if [[ -n ${DM:-} && $DM != greetd ]]; then
    info "Вимикаю попередній екран входу: $DM"
    state_set PREV_DM "$DM"
    run sudo systemctl disable "$DM.service"
  fi
  run sudo systemctl enable greetd.service
  state_set ENABLED_GREETD 1
  DM=greetd
}

do_caelestia() {
  step "Встановлення Caelestia (CLI + shell + dotfiles)"
  must "$AUR" -S --needed caelestia-cli
  info "Зараз відкриється інсталятор Caelestia — оберіть компоненти (типові вже позначені)."
  info "AUR-помічник у ньому оберіть: $AUR"
  # caelestia кладе свій бекап (caelestia-backup.tar.zst) у поточну теку
  ( cd "$WORK_DIR" && run caelestia install ) || die "caelestia install завершився з помилкою. Лог: $LOG_FILE"
}

write_user_lua() {
  [[ -n "${USER_LUA_BLOCK:-}" ]] || return 0
  step "Особисті налаштування в ~/.config/caelestia/hypr-user.lua"
  local f="$CONFIG_HOME/caelestia/hypr-user.lua"
  local begin="-- >>> manjaro-caelestia (керується install.sh)"
  local end="-- <<< manjaro-caelestia"
  if (( DRY_RUN )); then printf '%s\n%s%s\n' "$begin" "$USER_LUA_BLOCK" "$end"; return; fi
  mkdir -p "$(dirname "$f")"; touch "$f"
  # прибрати старий блок і дописати новий
  awk -v b="$begin" -v e="$end" '$0==b{skip=1} !skip{print} $0==e{skip=0}' "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  sed -i -e ':a' -e '/^\n*$/{$d;N;ba' -e '}' "$f"   # прибрати порожні рядки в кінці
  printf '\n%s\n%s%s\n' "$begin" "$USER_LUA_BLOCK" "$end" >>"$f"
  ok "Записано в $f"
}

do_wallpapers() {
  local pics; pics="$(xdg-user-dir PICTURES 2>/dev/null || echo "$HOME/Pictures")"
  local dir="$pics/Wallpapers"
  mkdir -p "$dir"
  if [[ -z "$(ls -A "$dir" 2>/dev/null)" && -d /usr/share/backgrounds ]]; then
    find /usr/share/backgrounds -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) \
      -size +100k 2>/dev/null | head -n 15 | while read -r w; do run cp -n "$w" "$dir/"; done
    ok "Скопійовано шпалери Manjaro в $dir (змінити: >wallpaper у лаунчері)"
  fi
}

do_fish_shell() {
  step "Fish як оболонка за замовчуванням"
  state_set PREV_SHELL "$(getent passwd "$USER" | cut -d: -f7)"
  run sudo chsh -s /usr/bin/fish "$USER"
}

verify_install() {  # 0 = Caelestia готова до роботи
  step "Перевірка"
  (( DRY_RUN )) && { ok "dry-run — пропускаю"; return 0; }
  local good=1 v; v="$(pacman -Q hyprland 2>/dev/null | awk '{print $2}')"
  if hypr_version_ok "$v"; then ok "Hyprland $v"; else warn "Hyprland ${v:-не встановлено} — потрібно ≥ $MIN_HYPRLAND, Caelestia не запуститься."; good=0; fi
  for p in caelestia-cli caelestia-shell; do
    if pkg_installed "$p"; then ok "$p $(pacman -Q "$p" | awk '{print $2}')"; else warn "$p не встановлено"; good=0; fi
  done
  if [[ -f "$CONFIG_HOME/hypr/hyprland.lua" ]]; then ok "Конфіг Hyprland на місці"; else warn "Немає ~/.config/hypr/hyprland.lua"; good=0; fi
  if ls /usr/share/wayland-sessions/hypr*.desktop >/dev/null 2>&1; then ok "Сесія Hyprland з'явиться в меню входу"
  else warn "Немає файлу сесії Hyprland у /usr/share/wayland-sessions"; good=0; fi
  (( good ))
}

# --------------------------------------------------------------------------- #
#  Повний перехід: видалення старого DE
# --------------------------------------------------------------------------- #
# Ніколи не видаляти — їх використовує Caelestia або вони потрібні системі
KEEP_PKGS=(
  thunar thunar-volman thunar-archive-plugin tumbler gvfs gvfs-mtp
  gnome-keyring polkit-gnome networkmanager network-manager-applet
  xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-hyprland xdg-user-dirs xdg-utils
  pipewire pipewire-pulse pipewire-alsa pipewire-jack pipewire-audio wireplumber
  bluez bluez-utils foot fish firefox greetd greetd-tuigreet
  qt6-base qt6-wayland qt6-declarative qt6-svg kvantum papirus-icon-theme adw-gtk-theme
  pamac-gtk pamac-gtk3 pamac-cli libpamac manjaro-system mhwd
)

DE_DMS=(sddm lightdm gdm lxdm)

# stdout: "пакет залежні1 залежні2 …" для кожного з аргументів
required_by_map() {
  LC_ALL=C pacman -Qi "$@" 2>/dev/null | awk '
    /^Name +:/        { name=$3 }
    /^Required By +:/ { inreq=1; sub(/^Required By +: */, ""); line=$0; next }
    inreq && /^[A-Z][A-Za-z ]+ +: / { inreq=0; print name, line; next }
    inreq             { line=line " " $0 }'
}

# stdin: кандидати → stdout: ті, що можна безпечно видалити
# (пакет лишається, якщо від нього залежить будь-що поза списком видалення)
filter_removable() {
  local -A cand=()
  local p name reqs r changed=1
  while read -r p; do [[ -n $p ]] && cand[$p]=1; done
  for p in "${KEEP_PKGS[@]}"; do unset "cand[$p]"; done
  while (( changed && ${#cand[@]} )); do
    changed=0
    while read -r name reqs; do
      [[ -n ${cand[$name]:-} ]] || continue
      for r in $reqs; do
        [[ $r == None ]] && continue
        if [[ -z ${cand[$r]:-} ]]; then unset "cand[$name]"; changed=1; break; fi
      done
    done < <(required_by_map "${!cand[@]}")
  done
  (( ${#cand[@]} )) && printf '%s\n' "${!cand[@]}" | sort
  return 0
}

# $1 = 1, якщо видаляти й програми DE (Dolphin, Konsole…). stdout: кандидати
de_candidates() {
  local with_apps="$1" groups=() extra=() g p
  if pkg_installed plasma-workspace; then
    DE_KIND="KDE Plasma"
    groups=(plasma)
    extra=(plasma-meta plasma-desktop plasma-workspace plasma-x11-session kwin sddm sddm-kcm
           sddm-breath-theme manjaro-kde-settings manjaro-settings-manager-kcm
           manjaro-settings-manager-knotifier breath-wallpapers kde-gtk-config plasma-browser-integration)
    if (( with_apps )); then
      groups+=(kde-applications kde-system kde-utilities kde-graphics kde-multimedia kde-network kde-office)
      extra+=(kde-applications-meta dolphin konsole kate kwrite okular gwenview spectacle ark yakuake
              kwalletmanager kcalc filelight partitionmanager kinfocenter discover)
    fi
  elif pkg_installed xfce4-session; then
    DE_KIND="Xfce"
    groups=(xfce4)
    extra=(manjaro-xfce-settings lightdm lightdm-gtk-greeter lightdm-gtk-greeter-settings
           light-locker xfce4-panel-profiles)
    (( with_apps )) && groups+=(xfce4-goodies)
  elif pkg_installed gnome-shell; then
    DE_KIND="GNOME"
    groups=(gnome)
    extra=(gnome-shell gnome-session gdm manjaro-gnome-settings gnome-shell-extensions)
    (( with_apps )) && groups+=(gnome-extra)
  else
    DE_KIND=""; return 0
  fi
  {
    for g in "${groups[@]}"; do pacman -Qqg "$g" 2>/dev/null; done
    for p in "${extra[@]}"; do pkg_installed "$p" && echo "$p"; done
  } | sort -u
}

do_purge_de() {
  step "Повний перехід: видалення старого DE"
  if ! verify_install; then
    die "Caelestia/Hyprland ще не готові — старе DE не видаляю, щоб не лишитися без графіки.
Спершу виправте встановлення (./install.sh doctor)."
  fi
  case "${XDG_CURRENT_DESKTOP:-}" in
    *Hyprland*) ;;
    *) warn "Ви зараз НЕ в Hyprland. Найбезпечніше — спершу зайти в сесію Hyprland, переконатися, що все працює, і вже потім виконати: ./install.sh purge-de" ;;
  esac

  local with_apps=0
  ui_yesno "Видалити також програми старого DE?
(для KDE: Dolphin, Konsole, Kate, Okular, Gwenview, Spectacle, Ark…)

Ні — лишиться лише робочий стіл, програми залишаться." no && with_apps=1

  local cands list=() tmp
  tmp="$(mktemp)"
  de_candidates "$with_apps" >"$tmp"   # не в $(…), щоб DE_KIND лишився в цьому процесі
  cands="$(<"$tmp")"; rm -f "$tmp"
  if [[ -z $DE_KIND ]]; then ok "KDE / Xfce / GNOME не знайдено — нічого видаляти"; return 0; fi
  info "Аналізую залежності ($DE_KIND)…"
  mapfile -t list < <(filter_removable <<<"$cands")
  if (( ${#list[@]} == 0 )); then ok "Немає пакетів $DE_KIND, які можна безпечно видалити"; return 0; fi

  local listfile="$STATE_DIR/removed-de-$TS.txt"
  printf '%s\n' "${list[@]}" >"$listfile"

  local preview; preview="$(printf '%s  ' "${list[@]:0:60}")"
  (( ${#list[@]} > 60 )) && preview+="… (+$(( ${#list[@]} - 60 )))"
  ui_msg "Буде видалено $DE_KIND: ${#list[@]} пакетів.
Повний список: $listfile

$preview

Пакети, від яких залежить Caelestia чи інші програми, автоматично залишено.
Ваші файли й налаштування в домашній теці НЕ видаляються."

  ui_yesno "Точно видалити $DE_KIND (${#list[@]} пакетів)?

Повернути можна: ./install.sh rollback (перевстановить ці пакети)." no || { info "Скасовано"; return 0; }

  # Якщо видаляється поточний екран входу — спершу ставимо greetd
  local dm_pkg
  for dm_pkg in "${DE_DMS[@]}"; do
    if [[ $DM == "$dm_pkg" ]] && grep -qx "$dm_pkg" "$listfile"; then
      info "Екран входу $DM буде видалено — замінюю на greetd"
      do_greetd
      break
    fi
  done

  state_set REMOVED_DE_KIND "$DE_KIND"
  state_set REMOVED_DE_LIST "$listfile"

  info "Pacman покаже список і спитає підтвердження."
  run sudo pacman -Rns "${list[@]}" || die "pacman не зміг видалити пакети (нічого не змінено). Список: $listfile"

  local orph=()
  mapfile -t orph < <(pacman -Qdtq 2>/dev/null)
  if (( ${#orph[@]} )) && ui_yesno "Знайдено ${#orph[@]} осиротілих пакетів (більше ніхто не використовує). Видалити?" yes; then
    # залежності повернуться самі при rollback, тому в список не пишемо
    run sudo pacman -Rns "${orph[@]}" || warn "Не вдалося видалити осиротілі пакети — можна пізніше: sudo pacman -Rns \$(pacman -Qdtq)"
  fi
  ok "$DE_KIND видалено. Тепер ваша система — Hyprland + Caelestia."
}

cmd_purge_de() {
  preflight
  detect
  do_purge_de
  ui_msg "Готово. Перезавантажтесь — після цього відкриється екран входу ${DM:-greetd} з Hyprland."
}

cmd_install() {
  preflight
  detect

  ui_msg "Вітаю! Скрипт поставить Hyprland + Caelestia поруч із вашим поточним DE.
За замовчуванням поточне середовище ($DE) НЕ видаляється — у меню входу можна обирати між ними.
Повний перехід (видалення KDE/Xfce/GNOME) — окрема опція в меню або пізніше: ./install.sh purge-de

$(summary_text)"

  # ---- рішення щодо гілки
  local unstable_def=OFF
  hypr_version_ok "$REPO_HYPR" || unstable_def=ON

  local opts=(backup "Резервна копія поточних конфігів" ON)
  if [[ $BRANCH != unstable ]]; then
    opts+=(unstable "Перейти на гілку unstable (свіжі Qt/Hyprland, як в Arch)" "$unstable_def")
  fi
  (( HAS_PULSE ))  && opts+=(pipewire "Замінити PulseAudio на PipeWire (потрібно)" ON)
  (( HAS_NVIDIA )) && opts+=(nvidia "Налаштувати NVIDIA для Wayland" ON)
  [[ -z $DM ]]     && opts+=(greetd "Встановити екран входу greetd + tuigreet" ON)
  opts+=(kblayout "Розкладки клавіатури (напр. us,ua) у Hyprland" ON)
  opts+=(wallpapers "Скопіювати шпалери Manjaro в ~/Pictures/Wallpapers" ON)
  opts+=(fish "Зробити fish оболонкою за замовчуванням" OFF)
  if pkg_installed plasma-workspace || pkg_installed xfce4-session || pkg_installed gnome-shell; then
    opts+=(purge "ПОВНИЙ ПЕРЕХІД: видалити KDE/Xfce/GNOME після встановлення" OFF)
  fi

  local chosen
  chosen=" $(ui_checklist "Що зробити? (Пробіл — позначити, Enter — далі)" "${opts[@]}") " || exit 0
  sel() { [[ $chosen == *" $1 "* ]]; }

  if ! hypr_version_ok "$REPO_HYPR" && ! sel unstable && [[ $BRANCH != unstable ]]; then
    ui_yesno "У репозиторії гілки '$BRANCH' Hyprland $REPO_HYPR, а Caelestia потребує ≥ $MIN_HYPRLAND.
Без гілки unstable Caelestia, найімовірніше, НЕ запуститься.

Все одно продовжити?" no || exit 0
  fi
  sel unstable && warn "Гілка unstable = майже Arch. Оновлюйтесь регулярно (./install.sh update)."

  USER_LUA_BLOCK=""
  if sel kblayout; then
    local layouts opts_kb
    layouts="$(ui_input "Розкладки через кому (перша — основна):" "us,ua")"
    opts_kb="$(ui_input "Перемикання розкладки (xkb options).
grp:win_space_toggle = Super+Space, grp:alt_shift_toggle = Alt+Shift, grp:caps_toggle = CapsLock" "grp:win_space_toggle")"
    USER_LUA_BLOCK+="-- Клавіатура
hl.config({ input = { kb_layout = \"$layouts\", kb_options = \"$opts_kb\" } })
"
  fi

  ui_yesno "Все готово до встановлення. Це займе 10–40 хв (залежно від інтернету й CPU — дещо збирається з AUR).

Почати?" yes || exit 0

  state_set PREV_DM "$DM"
  state_set INSTALLED_AT "$TS"

  if sel backup; then do_backup; else WORK_DIR="$BACKUP_ROOT/$TS"; mkdir -p "$WORK_DIR"; fi
  sel unstable && do_branch_unstable
  do_system_update
  sel pipewire && do_pipewire
  do_aur_helper
  sel nvidia && do_nvidia
  do_caelestia
  write_user_lua
  sel greetd && do_greetd
  sel wallpapers && do_wallpapers
  sel fish && do_fish_shell
  if sel purge; then
    do_purge_de   # сам перевіряє verify_install і зупиняється, якщо щось не так
  else
    verify_install || warn "Є проблеми — запустіть ./install.sh doctor"
  fi

  ui_msg "Готово! 🎉

1. Перезавантажтесь (особливо якщо ставили NVIDIA/greetd).
2. На екрані входу оберіть сесію «Hyprland».

Основні клавіші:
  Super           — лаунчер
  Super + T       — термінал (foot)
  Super + W / E   — браузер / файли
  Super + Q       — закрити вікно
  Super + 1…0     — робочі столи
  Ctrl+Alt+Del    — меню сесії
  Super + L       — блокування

Свої зміни — тільки в ~/.config/caelestia/hypr-user.lua та hypr-vars.lua
(НЕ в ~/.config/hypr — їх перезапише оновлення).

Оновлення:   ./install.sh update
Якщо панель зникла після оновлення: ./install.sh fix
Відкат:      ./install.sh rollback
Лог:         $LOG_FILE"
}

# --------------------------------------------------------------------------- #
#  Інші команди
# --------------------------------------------------------------------------- #
need_aur() { detect; [[ -n $AUR ]] || die "Не знайдено paru/yay. Спершу запустіть ./install.sh"; }

shell_broken() {  # 0 = quickshell не запуститься через зламані бібліотеки
  local qs; qs="$(command -v qs || command -v quickshell || true)"
  [[ -n $qs ]] || return 0
  grep -q 'not found' < <(ldd "$qs" 2>/dev/null) && return 0
  "$qs" --version >/dev/null 2>&1 || return 0
  return 1
}

cmd_update() {
  have caelestia || die "Caelestia не встановлено. Запустіть ./install.sh"
  step "Оновлення системи та Caelestia"
  must caelestia update
  if shell_broken; then
    warn "Quickshell зламався після оновлення (ймовірно, оновився Qt)."
    ui_yesno "Перезібрати quickshell і caelestia-shell зараз?" yes && cmd_fix
  else ok "Усе працює"; fi
}

cmd_fix() {
  need_aur
  step "Перезбирання Qt-залежних AUR-пакетів"
  local pkgs=()
  for p in quickshell-git quickshell qt6-m3shapes-git caelestia-lib caelestia-shell caelestia-cli; do
    pkg_installed "$p" && pacman -Qmq "$p" >/dev/null 2>&1 && pkgs+=("$p")
  done
  (( ${#pkgs[@]} )) || die "Немає AUR-пакетів Caelestia для перезбирання."
  info "Перезбираю: ${pkgs[*]}"
  must "$AUR" -S --rebuild "${pkgs[@]}"
  if pgrep -x Hyprland >/dev/null; then run caelestia shell -r -d >/dev/null || true; fi
  ok "Готово"
}

cmd_doctor() {
  detect
  step "Діагностика"
  summary_text
  echo
  local v
  for p in hyprland quickshell-git caelestia-shell caelestia-cli caelestia-lib xdg-desktop-portal-hyprland; do
    v="$(pacman -Q "$p" 2>/dev/null | awk '{print $2}')"
    [[ -n $v ]] && ok "$p $v" || warn "$p — не встановлено"
  done
  [[ -n $INST_HYPR ]] && ! hypr_version_ok "$INST_HYPR" && warn "Встановлений Hyprland замалий для Lua-конфігу Caelestia (≥ $MIN_HYPRLAND)"
  if shell_broken; then warn "quickshell не запускається → ./install.sh fix"; else ok "quickshell запускається"; fi
  # shellcheck disable=SC2088
  [[ -f "$CONFIG_HOME/hypr/hyprland.lua" ]] && ok "Конфіг ~/.config/hypr/hyprland.lua є" || warn "Немає ~/.config/hypr/hyprland.lua"
  if [[ -d "$CONFIG_HOME/hypr" ]] && [[ -n "$(find "$CONFIG_HOME/hypr" -name '*.conf' -newer "$CONFIG_HOME/hypr/hyprland.lua" 2>/dev/null)" ]]; then
    warn "У ~/.config/hypr є .conf файли — Hyprland ≥ 0.57 їх не читає"
  fi
  ls /usr/share/wayland-sessions/ 2>/dev/null | sed 's/^/   сесія: /'
  (( HAS_NVIDIA )) && { [[ -f /etc/modprobe.d/nvidia-hyprland.conf ]] && ok "NVIDIA modeset налаштовано" || warn "NVIDIA без modeset → ./install.sh (опція NVIDIA)"; }
  [[ -f "$STATE_FILE" ]] && { echo; info "Стан скрипта ($STATE_FILE):"; sed 's/^/   /' "$STATE_FILE"; }
  return 0
}

cmd_rollback() {
  detect
  step "Відкат"
  local backup; backup="$(state_get BACKUP_DIR)"
  if [[ -z $backup || ! -d $backup ]]; then
    local list=(); mapfile -t list < <(ls -1d "$BACKUP_ROOT"/*/ 2>/dev/null | sed 's:/$::')
    (( ${#list[@]} )) || die "Резервних копій у $BACKUP_ROOT не знайдено."
    backup="${list[-1]}"
  fi
  ui_yesno "Відновити конфіги з копії:
$backup

Поточні конфіги Caelestia буде переміщено (не видалено) в ~/.cache/manjaro-caelestia-removed-$TS" yes || exit 0

  local trash="$HOME/.cache/manjaro-caelestia-removed-$TS"; mkdir -p "$trash"
  for p in "${MANAGED_PATHS[@]}"; do
    if [[ -e "$HOME/$p" ]]; then mkdir -p "$trash/$(dirname "$p")"; must mv "$HOME/$p" "$trash/$p"; fi
  done
  if [[ -f "$backup/configs.tar.gz" ]]; then must tar -xzf "$backup/configs.tar.gz" -C "$HOME"; ok "Конфіги відновлено"; fi

  local rm_list rm_kind
  rm_list="$(state_get REMOVED_DE_LIST)"; rm_kind="$(state_get REMOVED_DE_KIND)"
  if [[ -n $rm_list && -f $rm_list ]] && ui_yesno "Повернути $rm_kind? (перевстановити $(wc -l <"$rm_list") пакетів)" yes; then
    local pk=(); mapfile -t pk <"$rm_list"
    run sudo pacman -S --needed "${pk[@]}" || warn "Частину пакетів не вдалося встановити (могли зникнути з репозиторіїв). Список: $rm_list"
    state_set REMOVED_DE_LIST ""
  fi

  if [[ "$(state_get ENABLED_GREETD)" == 1 ]]; then
    local prev; prev="$(state_get PREV_DM)"
    if ui_yesno "Вимкнути greetd${prev:+ і повернути $prev}?" yes; then
      run sudo systemctl disable greetd.service
      [[ -n $prev ]] && run sudo systemctl enable "$prev.service"
    fi
  fi

  local prev_shell; prev_shell="$(state_get PREV_SHELL)"
  [[ -n $prev_shell ]] && ui_yesno "Повернути оболонку $prev_shell?" yes && run sudo chsh -s "$prev_shell" "$USER"

  if ui_yesno "Видалити пакети Caelestia (caelestia-cli, caelestia-shell, quickshell)?
Hyprland та інші програми залишаться." no; then
    local rm=(); for p in caelestia-cli caelestia-shell quickshell-git qt6-m3shapes-git caelestia-lib; do pkg_installed "$p" && rm+=("$p"); done
    (( ${#rm[@]} )) && run sudo pacman -Rns "${rm[@]}"
  fi

  local prev_branch; prev_branch="$(state_get PREV_BRANCH)"
  if [[ -n $prev_branch && $prev_branch != "$BRANCH" ]] && ui_yesno "Повернутися на гілку '$prev_branch'?
(буде виконано pacman -Syyuu — пакети відкотяться до версій гілки)" no; then
    run sudo pacman-mirrors --api --set-branch "$prev_branch"
    run sudo pacman-mirrors --fasttrack 5 || true
    run sudo pacman -Syyuu
  fi
  ok "Відкат завершено. Перезавантажтесь і оберіть попереднє DE в меню входу."
}

usage() {
  cat <<'EOF'
Manjaro-caelestia — перехід з Manjaro на Hyprland + Caelestia shell

Використання: ./install.sh [команда] [прапорці]

Команди:
  install    встановлення (типово, інтерактивне меню)
  update     оновити систему й dotfiles Caelestia
  fix        перезібрати quickshell/caelestia-shell після оновлення Qt
  doctor     діагностика
  purge-de   повний перехід: видалити KDE/Xfce/GNOME (після перевірки Hyprland)
  rollback   повернути попередні конфіги / DE

Прапорці:
  --text     без whiptail, лише текстові запитання
  --dry-run  нічого не змінювати, лише показати команди
  -v         версія
  -h         ця довідка
EOF
}

# --------------------------------------------------------------------------- #
main() {
  local cmd=install
  while (( $# )); do
    case "$1" in
      install|update|fix|doctor|rollback) cmd="$1" ;;
      purge-de|purge-kde) cmd=purge_de ;;
      --text) USE_TUI=0 ;;
      --dry-run) DRY_RUN=1 ;;
      -v|--version) echo "manjaro-caelestia $VERSION"; exit 0 ;;
      -h|--help) usage; exit 0 ;;
      *) die "Невідомий аргумент: $1 (див. --help)" ;;
    esac
    shift
  done
  [[ -t 0 ]] || [[ -e /dev/tty ]] || die "Потрібен інтерактивний термінал."
  (( USE_TUI )) && [[ -z "${TERM:-}" || "${TERM:-}" == dumb ]] && USE_TUI=0
  mkdir -p "$STATE_DIR"
  _log "manjaro-caelestia $VERSION: $cmd (dry-run=$DRY_RUN)"
  "cmd_$cmd"
}

main "$@"
