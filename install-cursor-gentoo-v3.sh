#!/usr/bin/env bash
# install-cursor-gentoo-v3.sh
# Cursor IDE installer for Gentoo (system or user scope)
#
# Robust Cursor installer/updater for Gentoo KDE/OpenRC/Systemd desktops.
#
# v3 adds:
#   - Re-runnable install/update behavior.
#   - Installed-version check.
#   - Remote latest-version discovery.
#   - If installed version is current: skip AppImage download and repair wrapper/menu/icon only.
#   - If installed version is old/unknown: download/install latest.
#   - LOCAL_APPIMAGE support for Laragon/manual transfer.
#   - Launch-time auto-update via /usr/local/bin/cursor wrapper.
#   - Local icon storage under /opt/cursor/icons/ (customize cursor-update.png for update badge).
#
# Default system-wide install/update:
#   sudo ./install-cursor-gentoo-v3.sh
#
# User-only install/update:
#   INSTALL_SCOPE=user ./install-cursor-gentoo-v3.sh
#
# Force reinstall even if same version:
#   FORCE_UPDATE=YES sudo ./install-cursor-gentoo-v3.sh
#
# Use local AppImage:
#   LOCAL_APPIMAGE=/root/Cursor.AppImage sudo ./install-cursor-gentoo-v3.sh
#
# Uninstall:
#   sudo ./install-cursor-gentoo-v3.sh uninstall

set -Eeuo pipefail
IFS=$'\n\t'

ACTION="${1:-install}"

INSTALL_SCOPE="${INSTALL_SCOPE:-system}"        # system | user
INSTALL_USER="${INSTALL_USER:-${SUDO_USER:-${USER:-}}}"
SKIP_EMERGE="${SKIP_EMERGE:-NO}"
KEEP_OLD="${KEEP_OLD:-YES}"
FORCE_UPDATE="${FORCE_UPDATE:-NO}"
LOCAL_APPIMAGE="${LOCAL_APPIMAGE:-}"
ALLOW_UNKNOWN_REMOTE_SKIP="${ALLOW_UNKNOWN_REMOTE_SKIP:-NO}"
AUTO_UPDATE_ON_LAUNCH="${AUTO_UPDATE_ON_LAUNCH:-YES}"
UPDATE_USE_PKEXEC="${UPDATE_USE_PKEXEC:-YES}"

APPIMAGE_NAME="cursor.AppImage"
ICON_CUSTOM_FLAG=".customized"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64)
    PLATFORM_API="linux-x64"
    API2_PLATFORM="linux-x64"
    OLD_APPIMAGE_URL="https://downloader.cursor.sh/linux/appImage/x64"
    ;;
  aarch64|arm64)
    PLATFORM_API="linux-arm64"
    API2_PLATFORM="linux-arm64"
    OLD_APPIMAGE_URL="https://downloader.cursor.sh/linux/appImage/arm64"
    ;;
  *)
    PLATFORM_API="linux-x64"
    API2_PLATFORM="linux-x64"
    OLD_APPIMAGE_URL="https://downloader.cursor.sh/linux/appImage/x64"
    ;;
esac

# Current official-ish API/download paths. Cursor has changed these before,
# so v3 tries several and supports LOCAL_APPIMAGE as the guaranteed fallback.
CURSOR_PAGE_URL="${CURSOR_PAGE_URL:-https://cursor.com/download}"
CURSOR_WEB_API_URL="${CURSOR_WEB_API_URL:-https://www.cursor.com/api/download?platform=${PLATFORM_API}&releaseTrack=stable}"
CURSOR_API2_URL="${CURSOR_API2_URL:-https://api2.cursor.sh/updates/download/golden/${API2_PLATFORM}/cursor/latest}"
CURSOR_URL="${CURSOR_URL:-}"    # Explicit override if supplied.

SYSTEM_PREFIX="/opt/cursor"
SYSTEM_BIN="/usr/local/bin/cursor"
SYSTEM_DESKTOP="/usr/share/applications/cursor.desktop"
SYSTEM_ICON_DIR="/usr/share/icons/hicolor/512x512/apps"
SYSTEM_ICON="${SYSTEM_ICON_DIR}/cursor.png"
SYSTEM_ICON_SVG="/usr/share/icons/hicolor/scalable/apps/cursor.svg"
SYSTEM_VERSION_FILE="${SYSTEM_PREFIX}/version.txt"
SYSTEM_SOURCE_FILE="${SYSTEM_PREFIX}/source-url.txt"
SYSTEM_INSTALLED_AT_FILE="${SYSTEM_PREFIX}/installed-at.txt"
SYSTEM_ICONS_DIR="${SYSTEM_PREFIX}/icons"
SYSTEM_ICON_APP="${SYSTEM_ICONS_DIR}/appimage.png"
SYSTEM_ICON_APP_SVG="${SYSTEM_ICONS_DIR}/appimage.svg"
SYSTEM_ICON_ACTIVE="${SYSTEM_ICONS_DIR}/cursor.png"
SYSTEM_ICON_ACTIVE_SVG="${SYSTEM_ICONS_DIR}/cursor.svg"
SYSTEM_ICON_UPDATE="${SYSTEM_ICONS_DIR}/cursor-update.png"
SYSTEM_ICON_UPDATE_SVG="${SYSTEM_ICONS_DIR}/cursor-update.svg"
SYSTEM_ICON_CUSTOM_FLAG="${SYSTEM_ICONS_DIR}/${ICON_CUSTOM_FLAG}"
SYSTEM_MAINT="${SYSTEM_PREFIX}/bin/cursor-maint"
SYSTEM_SUDOERS_EXAMPLE="${SYSTEM_PREFIX}/cursor-update.sudoers.example"

USER_HOME=""
USER_PREFIX=""
USER_BIN=""
USER_DESKTOP=""
USER_ICON_DIR=""
USER_ICON=""
USER_ICON_SVG=""
USER_VERSION_FILE=""
USER_SOURCE_FILE=""
USER_INSTALLED_AT_FILE=""

LATEST_VERSION=""
LATEST_URL=""
LATEST_FILENAME=""

log()  { printf '[cursor-gentoo-v3] %s\n' "$*"; }
warn() { printf '[cursor-gentoo-v3][warn] %s\n' "$*" >&2; }
die()  { printf '[cursor-gentoo-v3][fatal] %s\n' "$*" >&2; exit 1; }

is_root() {
  [[ "${EUID:-$(id -u)}" -eq 0 ]]
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing command: $1"
}

detect_user_paths() {
  if [[ -z "${INSTALL_USER:-}" ]]; then
    INSTALL_USER="$(id -un)"
  fi

  if is_root; then
    USER_HOME="$(getent passwd "$INSTALL_USER" | cut -d: -f6 || true)"
  else
    USER_HOME="${HOME}"
    INSTALL_USER="$(id -un)"
  fi

  [[ -n "$USER_HOME" && -d "$USER_HOME" ]] || die "Could not determine home directory for user: $INSTALL_USER"

  USER_PREFIX="${USER_HOME}/Applications/cursor"
  USER_BIN="${USER_HOME}/.local/bin/cursor"
  USER_DESKTOP="${USER_HOME}/.local/share/applications/cursor.desktop"
  USER_ICON_DIR="${USER_HOME}/.local/share/icons/hicolor/512x512/apps"
  USER_ICON="${USER_ICON_DIR}/cursor.png"
  USER_ICON_SVG="${USER_HOME}/.local/share/icons/hicolor/scalable/apps/cursor.svg"
  USER_VERSION_FILE="${USER_PREFIX}/version.txt"
  USER_SOURCE_FILE="${USER_PREFIX}/source-url.txt"
  USER_INSTALLED_AT_FILE="${USER_PREFIX}/installed-at.txt"
  USER_ICONS_DIR="${USER_PREFIX}/icons"
  USER_ICON_APP="${USER_ICONS_DIR}/appimage.png"
  USER_ICON_APP_SVG="${USER_ICONS_DIR}/appimage.svg"
  USER_ICON_ACTIVE="${USER_ICONS_DIR}/cursor.png"
  USER_ICON_ACTIVE_SVG="${USER_ICONS_DIR}/cursor.svg"
  USER_ICON_UPDATE="${USER_ICONS_DIR}/cursor-update.png"
  USER_ICON_UPDATE_SVG="${USER_ICONS_DIR}/cursor-update.svg"
  USER_ICON_CUSTOM_FLAG="${USER_ICONS_DIR}/${ICON_CUSTOM_FLAG}"
  USER_MAINT="${USER_PREFIX}/bin/cursor-maint"
}

owner_fix() {
  local path="$1"
  if is_root && [[ "$INSTALL_SCOPE" == "user" ]]; then
    chown -R "${INSTALL_USER}:${INSTALL_USER}" "$path" 2>/dev/null || true
  fi
}

install_gentoo_dependencies() {
  [[ "$SKIP_EMERGE" == "YES" ]] && {
    warn "SKIP_EMERGE=YES; not installing dependencies."
    return 0
  }

  if ! command -v emerge >/dev/null 2>&1; then
    warn "emerge not found; skipping Gentoo dependency install."
    return 0
  fi

  if ! is_root; then
    warn "Not root; skipping dependency emerge. Run as root once for FUSE/AppImage dependencies."
    return 0
  fi

  log "Installing AppImage/Desktop integration dependencies"

  emerge --ask=n --noreplace \
    net-misc/curl \
    sys-fs/fuse:0 \
    x11-misc/xdg-utils \
    dev-util/desktop-file-utils || {
      warn "Dependency install returned non-zero. Continuing; Cursor may still run if dependencies already exist."
    }
}

is_plain_semver() {
  [[ "$1" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]]
}

semver_from_text() {
  # Prints first Cursor-looking semantic version from stdin.
  # Accepts plain 3.7.36, 3.4, Cursor-3.4.17-x86_64.AppImage, JSON "version":"3.7.36", etc.
  local line candidate
  while IFS= read -r line || [[ -n "$line" ]]; do
    candidate="$(printf '%s' "$line" | tr -d '[:space:]')"
    if is_plain_semver "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  grep -Eoi 'Cursor[-_ ]?[0-9]+(\.[0-9]+){1,3}|[0-9]+(\.[0-9]+){1,3}[[:alnum:]_.-]*AppImage|"version"[[:space:]]*:[[:space:]]*"[0-9]+(\.[0-9]+){1,3}"|version[" ]*[:=][" ]*[0-9]+(\.[0-9]+){1,3}|[0-9]+(\.[0-9]+){1,3}[[:space:]]+Latest' \
    | head -n1 \
    | grep -Eo '[0-9]+(\.[0-9]+){1,3}' \
    | head -n1 || true
}

version_key() {
  # Convert 3.4.17 to comparable 000003.000004.000017.000000
  local v="$1"
  local IFS=.
  local a b c d
  read -r a b c d <<< "$v"
  printf '%06d.%06d.%06d.%06d\n' "${a:-0}" "${b:-0}" "${c:-0}" "${d:-0}"
}

version_ge() {
  [[ "$(version_key "$1")" > "$(version_key "$2")" || "$(version_key "$1")" == "$(version_key "$2")" ]]
}

appimage_version_from_file_name() {
  local file="$1"
  basename "$file" | semver_from_text || true
}

appimage_version_from_binary() {
  local file="$1"
  [[ -x "$file" ]] || return 0

  local out=""
  out="$(timeout 10 "$file" --version 2>&1 || true)"
  if [[ -n "$out" ]]; then
    echo "$out" | semver_from_text || true
    return 0
  fi

  # Fallback: strings can be large, but this is bounded by grep head.
  if command -v strings >/dev/null 2>&1; then
    strings "$file" 2>/dev/null | grep -E 'Cursor|version|[0-9]+\.[0-9]+' | head -n 200 | semver_from_text || true
  fi
}

installed_version() {
  local app_path="$1"
  local version_file="$2"

  if [[ -s "$version_file" ]]; then
    head -n1 "$version_file" | semver_from_text || true
    return 0
  fi

  if [[ -f "$app_path" ]]; then
    appimage_version_from_binary "$app_path" || true
  fi
}

url_headers_and_effective() {
  local url="$1"
  local tmp_headers tmp_effective
  tmp_headers="$(mktemp)"
  tmp_effective="$(mktemp)"

  if curl -fsSIL --connect-timeout 15 --max-time 60 \
      -A "Mozilla/5.0 Gentoo Cursor Installer" \
      -D "$tmp_headers" \
      -o /dev/null \
      -w '%{url_effective}' \
      "$url" > "$tmp_effective" 2>/dev/null; then
    cat "$tmp_headers"
    echo
    echo "effective-url: $(cat "$tmp_effective")"
  fi

  rm -f "$tmp_headers" "$tmp_effective"
}

discover_latest_from_headers() {
  local url="$1"
  local hdr version filename effective

  hdr="$(url_headers_and_effective "$url" || true)"
  [[ -n "$hdr" ]] || return 1

  filename="$(printf '%s\n' "$hdr" | grep -Ei 'content-disposition:|location:|effective-url:' | grep -Eo 'Cursor[^ ;"]+AppImage|cursor[^ ;"]+AppImage' | head -n1 || true)"
  effective="$(printf '%s\n' "$hdr" | grep -Ei 'location:|effective-url:' | tail -n1 | sed 's/^[^:]*:[[:space:]]*//' || true)"
  version="$(printf '%s\n%s\n%s\n' "$hdr" "$filename" "$effective" | semver_from_text || true)"

  if [[ -n "$version" ]]; then
    LATEST_VERSION="$version"
    LATEST_URL="$url"
    LATEST_FILENAME="$filename"
    return 0
  fi

  return 1
}

fetch_web_api_json() {
  curl -fsSL --connect-timeout 15 --max-time 60 \
    -A "Mozilla/5.0 Gentoo Cursor Installer" \
    "$CURSOR_WEB_API_URL" 2>/dev/null || true
}

parse_web_api_json() {
  local json="$1"
  local version download_url

  [[ -n "$json" ]] || return 1
  [[ "$json" == *'"downloadUrl"'* ]] || return 1

  version="$(printf '%s' "$json" | grep -Eo '"version"[[:space:]]*:[[:space:]]*"[0-9]+(\.[0-9]+){1,3}"' | grep -Eo '[0-9]+(\.[0-9]+){1,3}' | head -n1 || true)"
  download_url="$(printf '%s' "$json" | grep -Eo '"downloadUrl"[[:space:]]*:[[:space:]]*"https?://[^"]+"' | sed -E 's/.*"downloadUrl"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/' | head -n1 || true)"

  [[ -n "$version" && -n "$download_url" ]] || return 1
  WEB_API_VERSION="$version"
  WEB_API_DOWNLOAD_URL="$download_url"
  return 0
}

discover_latest_from_web_api() {
  local json
  WEB_API_VERSION=""
  WEB_API_DOWNLOAD_URL=""

  json="$(fetch_web_api_json)"
  parse_web_api_json "$json" || return 1

  LATEST_VERSION="$WEB_API_VERSION"
  LATEST_URL="$WEB_API_DOWNLOAD_URL"
  LATEST_FILENAME="$(basename "$WEB_API_DOWNLOAD_URL")"
  return 0
}

discover_latest_from_download_page() {
  discover_latest_from_web_api && return 0
  return 1
}

discover_latest_version() {
  LATEST_VERSION=""
  LATEST_URL=""
  LATEST_FILENAME=""

  if [[ -n "$LOCAL_APPIMAGE" ]]; then
    LATEST_VERSION="$(appimage_version_from_file_name "$LOCAL_APPIMAGE" || true)"
    [[ -n "$LATEST_VERSION" ]] || LATEST_VERSION="$(appimage_version_from_binary "$LOCAL_APPIMAGE" || true)"
    LATEST_URL="LOCAL_APPIMAGE:${LOCAL_APPIMAGE}"
    LATEST_FILENAME="$(basename "$LOCAL_APPIMAGE")"
    [[ -n "$LATEST_VERSION" ]] && return 0
    return 1
  fi

  if discover_latest_from_web_api; then
    return 0
  fi

  local urls=()
  if [[ -n "$CURSOR_URL" ]]; then
    urls+=("$CURSOR_URL")
  fi
  urls+=("$CURSOR_API2_URL" "$OLD_APPIMAGE_URL")

  local url
  for url in "${urls[@]}"; do
    if discover_latest_from_headers "$url"; then
      return 0
    fi
  done

  return 1
}

dns_diagnostics() {
  echo
  warn "DNS/download diagnostics:"
  for host in cursor.com www.cursor.com api2.cursor.sh downloads.cursor.com downloader.cursor.sh; do
    echo "---- $host ----" >&2
    getent hosts "$host" >&2 || true
  done

  echo >&2
  warn "Resolver config:"
  cat /etc/resolv.conf >&2 2>/dev/null || true

  echo >&2
  warn "Network quick test:"
  ping -c 1 1.1.1.1 >&2 2>/dev/null || true
  ping -c 1 cursor.com >&2 2>/dev/null || true
}

is_appimage_file() {
  local file="$1"
  [[ -s "$file" ]] || return 1
  head -c 4 "$file" | grep -q $'\x7fELF'
}

install_from_local_appimage() {
  local src="$1"
  local dest="$2"

  [[ -f "$src" ]] || die "LOCAL_APPIMAGE does not exist: $src"

  if ! is_appimage_file "$src"; then
    warn "LOCAL_APPIMAGE does not look like an ELF/AppImage file:"
    file "$src" 2>/dev/null || true
    die "Refusing to install invalid LOCAL_APPIMAGE."
  fi

  mkdir -p "$(dirname "$dest")"

  if [[ -f "$dest" && "$KEEP_OLD" == "YES" ]]; then
    cp -f "$dest" "${dest}.previous.$(date +%Y%m%d-%H%M%S)" || true
  fi

  cp -f "$src" "$dest"
  chmod 0755 "$dest"
  log "Installed Cursor AppImage from local file: $src"
}

download_one_url() {
  local url="$1"
  local dest="$2"
  local tmp="${dest}.download"

  log "Trying Cursor URL: $url"

  rm -f "$tmp"

  if curl -fL --retry 3 --retry-delay 2 \
      --connect-timeout 15 \
      --max-time 900 \
      -A "Mozilla/5.0 Gentoo Cursor Installer" \
      -o "$tmp" \
      "$url"; then
    if is_appimage_file "$tmp"; then
      mv -f "$tmp" "$dest"
      chmod 0755 "$dest"
      log "Downloaded valid Cursor AppImage from: $url"
      return 0
    fi

    warn "Downloaded file from $url is not an AppImage/ELF:"
    file "$tmp" 2>/dev/null || true
    rm -f "$tmp"
    return 1
  fi

  rm -f "$tmp"
  return 1
}

download_cursor() {
  local dest="$1"

  need_cmd curl
  mkdir -p "$(dirname "$dest")"

  if [[ -f "$dest" && "$KEEP_OLD" == "YES" ]]; then
    cp -f "$dest" "${dest}.previous.$(date +%Y%m%d-%H%M%S)" || true
  fi

  if [[ -n "$LOCAL_APPIMAGE" ]]; then
    install_from_local_appimage "$LOCAL_APPIMAGE" "$dest"
    return 0
  fi

  local urls=()
  local json web_download_url

  if [[ -n "$CURSOR_URL" ]]; then
    urls+=("$CURSOR_URL")
  fi

  if [[ -n "$LATEST_URL" && "$LATEST_URL" == http* ]]; then
    urls+=("$LATEST_URL")
  fi

  json="$(fetch_web_api_json)"
  if parse_web_api_json "$json"; then
    [[ -n "$LATEST_VERSION" ]] || LATEST_VERSION="$WEB_API_VERSION"
    urls+=("$WEB_API_DOWNLOAD_URL")
  fi

  # api2 latest redirect and legacy downloader fallback.
  urls+=(
    "$CURSOR_API2_URL"
    "$OLD_APPIMAGE_URL"
  )

  local url seen=()
  for url in "${urls[@]}"; do
    [[ -n "$url" ]] || continue
    local duplicate="NO"
    local seen_url
    for seen_url in "${seen[@]}"; do
      if [[ "$seen_url" == "$url" ]]; then
        duplicate="YES"
        break
      fi
    done
    [[ "$duplicate" == "YES" ]] && continue
    seen+=("$url")

    if download_one_url "$url" "$dest"; then
      return 0
    fi
  done

  dns_diagnostics

  cat >&2 <<EOF

Could not download Cursor automatically.

Manual/Laragon workaround:
  1. On Windows, open:
       https://cursor.com/download
  2. Download Linux AppImage x64.
  3. Put the AppImage in Laragon's web root.
  4. On Gentoo:
       cd /root
       wget http://WINDOWS-IP/Cursor.AppImage -O Cursor.AppImage
       LOCAL_APPIMAGE=/root/Cursor.AppImage sudo ./install-cursor-gentoo-v3.sh

EOF

  die "All Cursor download URLs failed."
}

write_svg_icon() {
  local icon_svg="$1"
  mkdir -p "$(dirname "$icon_svg")"

  cat > "$icon_svg" <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256">
  <defs>
    <linearGradient id="g" x1="0" x2="1" y1="0" y2="1">
      <stop offset="0%" stop-color="#111827"/>
      <stop offset="55%" stop-color="#1f2937"/>
      <stop offset="100%" stop-color="#0ea5e9"/>
    </linearGradient>
  </defs>
  <rect x="16" y="16" width="224" height="224" rx="44" fill="url(#g)"/>
  <path d="M72 64 L184 128 L72 192 L96 128 Z" fill="#ffffff" opacity="0.94"/>
  <path d="M103 101 L154 128 L103 155 L114 128 Z" fill="#0ea5e9"/>
</svg>
EOF
  chmod 0644 "$icon_svg"
}

try_extract_icon() {
  local appimage="$1"
  local icon_png="$2"
  local icon_svg="$3"

  mkdir -p "$(dirname "$icon_png")" "$(dirname "$icon_svg")"

  local tmpdir
  tmpdir="$(mktemp -d /tmp/cursor-appimage-extract.XXXXXX)"

  (
    cd "$tmpdir"
    APPIMAGE_EXTRACT_AND_RUN=1 "$appimage" --appimage-extract >/dev/null 2>&1 || \
      "$appimage" --appimage-extract >/dev/null 2>&1 || true

    if [[ -d squashfs-root ]]; then
      local found_png found_svg
      found_png="$(find squashfs-root -type f \( -iname '*cursor*.png' -o -iname 'code.png' -o -iname '*.png' \) | grep -E '512|256|128|cursor|Cursor|code' | head -n1 || true)"
      found_svg="$(find squashfs-root -type f \( -iname '*cursor*.svg' -o -iname '*.svg' \) | grep -E 'cursor|Cursor|code' | head -n1 || true)"

      if [[ -n "$found_png" ]]; then
        cp -f "$found_png" "$icon_png"
        chmod 0644 "$icon_png"
      fi

      if [[ -n "$found_svg" ]]; then
        cp -f "$found_svg" "$icon_svg"
        chmod 0644 "$icon_svg"
      fi
    fi
  ) || true

  rm -rf "$tmpdir"

  if [[ ! -s "$icon_svg" ]]; then
    write_svg_icon "$icon_svg"
  fi
}

store_icons_from_appimage() {
  local appimage="$1"
  local icons_dir="$2"
  local icon_app="$3"
  local icon_app_svg="$4"
  local icon_active="$5"
  local icon_active_svg="$6"
  local icon_custom_flag="$7"
  local theme_icon_png="$8"
  local theme_icon_svg="$9"

  mkdir -p "$icons_dir"

  try_extract_icon "$appimage" "$icon_app" "$icon_app_svg"

  if [[ ! -f "$icon_custom_flag" ]]; then
    [[ -s "$icon_app" ]] && cp -f "$icon_app" "$icon_active"
    [[ -s "$icon_app_svg" ]] && cp -f "$icon_app_svg" "$icon_active_svg"
  fi

  if [[ -s "$icon_active" ]]; then
    mkdir -p "$(dirname "$theme_icon_png")"
    cp -f "$icon_active" "$theme_icon_png"
    chmod 0644 "$theme_icon_png"
  fi

  if [[ -s "$icon_active_svg" ]]; then
    mkdir -p "$(dirname "$theme_icon_svg")"
    cp -f "$icon_active_svg" "$theme_icon_svg"
    chmod 0644 "$theme_icon_svg"
  fi
}

update_available() {
  local app_path="$1"
  local version_file="$2"

  local current=""
  current="$(installed_version "$app_path" "$version_file" || true)"
  [[ -n "$current" ]] || return 1

  discover_latest_version || return 1
  [[ -n "$LATEST_VERSION" ]] || return 1

  if version_ge "$current" "$LATEST_VERSION"; then
    return 1
  fi

  return 0
}

select_desktop_icon_path() {
  local icons_dir="$1"
  local icon_active="$2"
  local icon_active_svg="$3"
  local icon_update="$4"
  local icon_update_svg="$5"
  local icon_app="$6"
  local update_pending="$7"

  if [[ "$update_pending" == "YES" ]]; then
    if [[ -f "$icon_update" ]]; then
      printf '%s\n' "$icon_update"
      return 0
    fi
    if [[ -f "$icon_update_svg" ]]; then
      printf '%s\n' "$icon_update_svg"
      return 0
    fi
  fi

  if [[ -f "$icon_active" ]]; then
    printf '%s\n' "$icon_active"
    return 0
  fi

  if [[ -f "$icon_active_svg" ]]; then
    printf '%s\n' "$icon_active_svg"
    return 0
  fi

  if [[ -f "$icon_app" ]]; then
    printf '%s\n' "$icon_app"
    return 0
  fi

  return 1
}

refresh_desktop_icon() {
  local desktop_path="$1"
  local bin_path="$2"
  local icons_dir="$3"
  local icon_active="$4"
  local icon_active_svg="$5"
  local icon_update="$6"
  local icon_update_svg="$7"
  local icon_app="$8"
  local app_path="$9"
  local version_file="${10}"
  local desktop_dir="${11}"
  local icon_base="${12}"

  local update_pending="NO"
  if update_available "$app_path" "$version_file"; then
    update_pending="YES"
  fi

  local icon_path=""
  icon_path="$(select_desktop_icon_path "$icons_dir" "$icon_active" "$icon_active_svg" "$icon_update" "$icon_update_svg" "$icon_app" "$update_pending" || true)"
  [[ -n "$icon_path" ]] || icon_path="cursor"

  write_desktop_file "$desktop_path" "$bin_path" "$icon_path"
  update_desktop_databases "$desktop_dir" "$icon_base"
}

install_maint_script() {
  local dest="$1"
  mkdir -p "$(dirname "$dest")"
  cp -f "$0" "$dest"
  chmod 0755 "$dest"
}

write_sudoers_example() {
  local dest="$1"
  local maint="$2"
  cat > "$dest" <<EOF
# Passwordless Cursor auto-update on launch (optional).
# Install with: visudo -f /etc/sudoers.d/cursor-update
#
# Replace YOUR_USERNAME with your login name.
YOUR_USERNAME ALL=(root) NOPASSWD: ${maint} launch-update, ${maint} refresh-icon
EOF
  chmod 0644 "$dest"
}

write_launcher_wrapper() {
  local bin_path="$1"
  local app_path="$2"
  local maint_path="$3"
  local prefix="$4"
  local scope="$5"
  mkdir -p "$(dirname "$bin_path")"

  cat > "$bin_path" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail

APPIMAGE="${app_path}"
MAINT="${maint_path}"
AUTO_UPDATE="\${CURSOR_AUTO_UPDATE:-${AUTO_UPDATE_ON_LAUNCH}}"
USE_PKEXEC="\${CURSOR_UPDATE_USE_PKEXEC:-${UPDATE_USE_PKEXEC}}"

run_maint() {
  local action="\$1"
  shift || true

  if [[ ! -x "\$MAINT" ]]; then
    return 1
  fi

  # Remote version check only reads metadata and does not need root.
  if [[ "\$action" == "needs-update" ]]; then
    INSTALL_SCOPE="${scope}" SKIP_EMERGE=YES "\$MAINT" "\$action" "\$@" && return 0
    return 1
  fi

  # User-scope icon refresh writes only under \$HOME.
  if [[ "\$action" == "refresh-icon" && "${scope}" == "user" ]]; then
    INSTALL_SCOPE="${scope}" SKIP_EMERGE=YES "\$MAINT" "\$action" "\$@" && return 0
    return 1
  fi

  if [[ -w "${prefix}" ]]; then
    INSTALL_SCOPE="${scope}" SKIP_EMERGE=YES "\$MAINT" "\$action" "\$@" && return 0
  fi

  if command -v sudo >/dev/null 2>&1 && sudo -n env INSTALL_SCOPE="${scope}" SKIP_EMERGE=YES "\$MAINT" "\$action" "\$@" 2>/dev/null; then
    return 0
  fi

  if [[ "\$USE_PKEXEC" == "YES" ]] && command -v pkexec >/dev/null 2>&1; then
    pkexec env INSTALL_SCOPE="${scope}" SKIP_EMERGE=YES "\$MAINT" "\$action" "\$@" 2>/dev/null && return 0
  fi

  return 1
}

if [[ ! -x "\$APPIMAGE" ]]; then
  echo "Cursor AppImage is missing or not executable: \$APPIMAGE" >&2
  exit 1
fi

if [[ "\$AUTO_UPDATE" == "YES" ]]; then
  if run_maint needs-update; then
    run_maint launch-update || \
      echo "[cursor] Update available but could not auto-update. Run: sudo \$MAINT launch-update" >&2
  else
    run_maint refresh-icon || true
  fi
else
  run_maint refresh-icon || true
fi

export ELECTRON_OZONE_PLATFORM_HINT="\${ELECTRON_OZONE_PLATFORM_HINT:-auto}"
export APPIMAGE_EXTRACT_AND_RUN="\${APPIMAGE_EXTRACT_AND_RUN:-}"

exec "\$APPIMAGE" "\$@"
EOF

  chmod 0755 "$bin_path"
}

write_wrapper() {
  write_launcher_wrapper "$1" "$2" "$3" "$4" "${5:-system}"
}

perform_install_finish() {
  local app_path="$1"
  local version_file="$2"
  local source_file="$3"
  local installed_at_file="$4"
  local prefix="$5"
  local icons_dir="$6"
  local icon_app="$7"
  local icon_app_svg="$8"
  local icon_active="$9"
  local icon_active_svg="${10}"
  local icon_update="${11}"
  local icon_update_svg="${12}"
  local icon_custom_flag="${13}"
  local theme_icon_png="${14}"
  local theme_icon_svg="${15}"
  local maint_path="${16}"
  local sudoers_example="${17}"
  local bin_path="${18}"
  local desktop_path="${19}"
  local desktop_dir="${20}"
  local icon_base="${21}"
  local scope="${22}"
  local did_download="${23}"

  local version=""
  version="$(installed_version "$app_path" "$version_file" || true)"
  [[ "$did_download" == "YES" && -n "$LATEST_VERSION" ]] && version="$LATEST_VERSION"

  store_icons_from_appimage "$app_path" "$icons_dir" "$icon_app" "$icon_app_svg" \
    "$icon_active" "$icon_active_svg" "$icon_custom_flag" "$theme_icon_png" "$theme_icon_svg"
  install_maint_script "$maint_path"
  [[ -n "$sudoers_example" ]] && write_sudoers_example "$sudoers_example" "$maint_path"
  write_launcher_wrapper "$bin_path" "$app_path" "$maint_path" "$prefix" "$scope"
  refresh_desktop_icon "$desktop_path" "$bin_path" "$icons_dir" "$icon_active" "$icon_active_svg" \
    "$icon_update" "$icon_update_svg" "$icon_app" "$app_path" "$version_file" "$desktop_dir" "$icon_base"
  write_metadata "$prefix" "$version_file" "$source_file" "$installed_at_file" "$version" "${LATEST_URL:-unknown}"
}

launch_update_common() {
  local app_path="$1"
  local version_file="$2"
  local source_file="$3"
  local installed_at_file="$4"
  local prefix="$5"
  local icons_dir="$6"
  local icon_app="$7"
  local icon_app_svg="$8"
  local icon_active="$9"
  local icon_active_svg="${10}"
  local icon_update="${11}"
  local icon_update_svg="${12}"
  local icon_custom_flag="${13}"
  local theme_icon_png="${14}"
  local theme_icon_svg="${15}"
  local maint_path="${16}"
  local sudoers_example="${17}"
  local bin_path="${18}"
  local desktop_path="${19}"
  local desktop_dir="${20}"
  local icon_base="${21}"
  local scope="${22}"

  SKIP_EMERGE=YES
  FORCE_UPDATE=NO

  local did_download="NO"
  if should_download "$app_path" "$version_file"; then
    download_cursor "$app_path"
    did_download="YES"
  fi

  perform_install_finish "$app_path" "$version_file" "$source_file" "$installed_at_file" \
    "$prefix" "$icons_dir" "$icon_app" "$icon_app_svg" "$icon_active" "$icon_active_svg" \
    "$icon_update" "$icon_update_svg" "$icon_custom_flag" "$theme_icon_png" "$theme_icon_svg" \
    "$maint_path" "$sudoers_example" "$bin_path" "$desktop_path" "$desktop_dir" "$icon_base" \
    "$scope" "$did_download"
}

refresh_icon_common() {
  local app_path="$1"
  local version_file="$2"
  local icons_dir="$3"
  local icon_active="$4"
  local icon_active_svg="$5"
  local icon_update="$6"
  local icon_update_svg="$7"
  local icon_app="$8"
  local bin_path="$9"
  local desktop_path="${10}"
  local desktop_dir="${11}"
  local icon_base="${12}"

  refresh_desktop_icon "$desktop_path" "$bin_path" "$icons_dir" "$icon_active" "$icon_active_svg" \
    "$icon_update" "$icon_update_svg" "$icon_app" "$app_path" "$version_file" "$desktop_dir" "$icon_base"
}

write_desktop_file() {
  local desktop_path="$1"
  local bin_path="$2"
  local icon_name="$3"

  mkdir -p "$(dirname "$desktop_path")"

  cat > "$desktop_path" <<EOF
[Desktop Entry]
Name=Cursor
Comment=AI code editor
GenericName=Code Editor
Exec=${bin_path} %U
Icon=${icon_name}
Type=Application
StartupNotify=true
StartupWMClass=Cursor
Categories=Development;IDE;TextEditor;
MimeType=text/plain;inode/directory;application/x-shellscript;application/json;application/xml;text/x-python;text/x-c;text/x-c++;text/x-java;text/x-php;text/x-ruby;text/x-go;text/x-rust;text/html;text/css;text/javascript;
Terminal=false
EOF

  chmod 0644 "$desktop_path"
}

write_metadata() {
  local prefix="$1"
  local version_file="$2"
  local source_file="$3"
  local installed_at_file="$4"
  local version="$5"
  local source="$6"

  mkdir -p "$prefix"
  [[ -n "$version" ]] && printf '%s\n' "$version" > "$version_file" || true
  printf '%s\n' "$source" > "$source_file"
  date -Is > "$installed_at_file"
}

update_desktop_databases() {
  local desktop_dir="$1"
  local icon_base="$2"

  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$desktop_dir" 2>/dev/null || true
  fi

  if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f "$icon_base" 2>/dev/null || true
  fi

  if command -v xdg-desktop-menu >/dev/null 2>&1; then
    xdg-desktop-menu forceupdate 2>/dev/null || true
  fi
}

should_download() {
  local app_path="$1"
  local version_file="$2"

  local current=""
  current="$(installed_version "$app_path" "$version_file" || true)"

  if [[ -n "$current" ]]; then
    log "Installed Cursor version: $current"
  else
    log "Installed Cursor version: unknown/not installed"
  fi

  if discover_latest_version; then
    log "Latest Cursor version found: $LATEST_VERSION"
    [[ -n "$LATEST_FILENAME" ]] && log "Latest filename hint: $LATEST_FILENAME"
    [[ -n "$LATEST_URL" ]] && log "Latest source hint: $LATEST_URL"
  else
    warn "Could not determine latest Cursor version."
  fi

  if [[ "$FORCE_UPDATE" == "YES" ]]; then
    log "FORCE_UPDATE=YES; will download/install."
    return 0
  fi

  if [[ ! -f "$app_path" ]]; then
    log "Cursor AppImage missing; will install."
    return 0
  fi

  if [[ -z "$LATEST_VERSION" ]]; then
    if [[ "$ALLOW_UNKNOWN_REMOTE_SKIP" == "YES" ]]; then
      warn "Remote version unknown and ALLOW_UNKNOWN_REMOTE_SKIP=YES; skipping download and repairing integration only."
      return 1
    fi
    warn "Remote version unknown; will download to avoid stale install."
    return 0
  fi

  if [[ -z "$current" ]]; then
    warn "Installed version unknown; will download/install latest."
    return 0
  fi

  if version_ge "$current" "$LATEST_VERSION"; then
    log "Cursor is current enough: installed=$current latest=$LATEST_VERSION"
    return 1
  fi

  log "Cursor is outdated: installed=$current latest=$LATEST_VERSION"
  return 0
}

install_system() {
  is_root || die "System install needs root. Use sudo or INSTALL_SCOPE=user."

  install_gentoo_dependencies

  mkdir -p "$SYSTEM_PREFIX" "$SYSTEM_ICONS_DIR" "$SYSTEM_ICON_DIR" "$(dirname "$SYSTEM_ICON_SVG")" "$(dirname "$SYSTEM_MAINT")"

  local app_path="${SYSTEM_PREFIX}/${APPIMAGE_NAME}"
  local did_download="NO"

  if should_download "$app_path" "$SYSTEM_VERSION_FILE"; then
    download_cursor "$app_path"
    did_download="YES"
  else
    log "Skipping AppImage download; repairing wrapper/menu/icon integration."
  fi

  perform_install_finish "$app_path" "$SYSTEM_VERSION_FILE" "$SYSTEM_SOURCE_FILE" "$SYSTEM_INSTALLED_AT_FILE" \
    "$SYSTEM_PREFIX" "$SYSTEM_ICONS_DIR" "$SYSTEM_ICON_APP" "$SYSTEM_ICON_APP_SVG" \
    "$SYSTEM_ICON_ACTIVE" "$SYSTEM_ICON_ACTIVE_SVG" "$SYSTEM_ICON_UPDATE" "$SYSTEM_ICON_UPDATE_SVG" \
    "$SYSTEM_ICON_CUSTOM_FLAG" "$SYSTEM_ICON" "$SYSTEM_ICON_SVG" "$SYSTEM_MAINT" "$SYSTEM_SUDOERS_EXAMPLE" \
    "$SYSTEM_BIN" "$SYSTEM_DESKTOP" "/usr/share/applications" "/usr/share/icons/hicolor" "system" "$did_download"

  log "System install/update complete."
  log "Run: cursor"
  log "Icons stored in: ${SYSTEM_ICONS_DIR}"
  log "Optional update badge icon: ${SYSTEM_ICON_UPDATE}"
  log "Optional passwordless auto-update: ${SYSTEM_SUDOERS_EXAMPLE}"
}

install_user() {
  detect_user_paths

  if is_root; then
    install_gentoo_dependencies
  else
    install_gentoo_dependencies || true
  fi

  mkdir -p "$USER_PREFIX" "$USER_ICONS_DIR" "$(dirname "$USER_BIN")" "$USER_ICON_DIR" "$(dirname "$USER_ICON_SVG")" "$(dirname "$USER_MAINT")"

  local app_path="${USER_PREFIX}/${APPIMAGE_NAME}"
  local did_download="NO"

  if should_download "$app_path" "$USER_VERSION_FILE"; then
    download_cursor "$app_path"
    did_download="YES"
  else
    log "Skipping AppImage download; repairing wrapper/menu/icon integration."
  fi

  perform_install_finish "$app_path" "$USER_VERSION_FILE" "$USER_SOURCE_FILE" "$USER_INSTALLED_AT_FILE" \
    "$USER_PREFIX" "$USER_ICONS_DIR" "$USER_ICON_APP" "$USER_ICON_APP_SVG" \
    "$USER_ICON_ACTIVE" "$USER_ICON_ACTIVE_SVG" "$USER_ICON_UPDATE" "$USER_ICON_UPDATE_SVG" \
    "$USER_ICON_CUSTOM_FLAG" "$USER_ICON" "$USER_ICON_SVG" "$USER_MAINT" "" \
    "$USER_BIN" "$USER_DESKTOP" "${USER_HOME}/.local/share/applications" "${USER_HOME}/.local/share/icons/hicolor" "user" "$did_download"

  owner_fix "$USER_PREFIX"
  owner_fix "$(dirname "$USER_BIN")"
  owner_fix "$(dirname "$USER_DESKTOP")"
  owner_fix "${USER_HOME}/.local/share/icons"

  if [[ ":${PATH}:" != *":${USER_HOME}/.local/bin:"* ]]; then
    warn "${USER_HOME}/.local/bin is not currently in PATH for this shell."
    warn 'Add this to ~/.bashrc if needed: export PATH="$HOME/.local/bin:$PATH"'
  fi

  log "User install/update complete for ${INSTALL_USER}."
  log "Run: ${USER_BIN}"
  log "Icons stored in: ${USER_ICONS_DIR}"
  log "Optional update badge icon: ${USER_ICON_UPDATE}"
}

uninstall_system() {
  is_root || die "System uninstall needs root."
  rm -f "$SYSTEM_BIN" "$SYSTEM_DESKTOP" "$SYSTEM_ICON" "$SYSTEM_ICON_SVG"
  rm -rf "$SYSTEM_PREFIX"
  update_desktop_databases "/usr/share/applications" "/usr/share/icons/hicolor"
  log "System Cursor install removed."
}

launch_update_system() {
  is_root || die "launch-update for system scope needs root."
  launch_update_common "${SYSTEM_PREFIX}/${APPIMAGE_NAME}" "$SYSTEM_VERSION_FILE" "$SYSTEM_SOURCE_FILE" \
    "$SYSTEM_INSTALLED_AT_FILE" "$SYSTEM_PREFIX" "$SYSTEM_ICONS_DIR" "$SYSTEM_ICON_APP" "$SYSTEM_ICON_APP_SVG" \
    "$SYSTEM_ICON_ACTIVE" "$SYSTEM_ICON_ACTIVE_SVG" "$SYSTEM_ICON_UPDATE" "$SYSTEM_ICON_UPDATE_SVG" \
    "$SYSTEM_ICON_CUSTOM_FLAG" "$SYSTEM_ICON" "$SYSTEM_ICON_SVG" "$SYSTEM_MAINT" "$SYSTEM_SUDOERS_EXAMPLE" \
    "$SYSTEM_BIN" "$SYSTEM_DESKTOP" "/usr/share/applications" "/usr/share/icons/hicolor" "system"
}

refresh_icon_system() {
  is_root || die "refresh-icon for system scope needs root."
  refresh_icon_common "${SYSTEM_PREFIX}/${APPIMAGE_NAME}" "$SYSTEM_VERSION_FILE" "$SYSTEM_ICONS_DIR" \
    "$SYSTEM_ICON_ACTIVE" "$SYSTEM_ICON_ACTIVE_SVG" "$SYSTEM_ICON_UPDATE" "$SYSTEM_ICON_UPDATE_SVG" \
    "$SYSTEM_ICON_APP" "$SYSTEM_BIN" "$SYSTEM_DESKTOP" "/usr/share/applications" "/usr/share/icons/hicolor"
}

needs_update_system() {
  update_available "${SYSTEM_PREFIX}/${APPIMAGE_NAME}" "$SYSTEM_VERSION_FILE"
}

uninstall_user() {
  detect_user_paths
  rm -f "$USER_BIN" "$USER_DESKTOP" "$USER_ICON" "$USER_ICON_SVG"
  rm -rf "$USER_PREFIX"
  update_desktop_databases "${USER_HOME}/.local/share/applications" "${USER_HOME}/.local/share/icons/hicolor"
  log "User Cursor install removed for ${INSTALL_USER}."
}

launch_update_user() {
  detect_user_paths
  launch_update_common "${USER_PREFIX}/${APPIMAGE_NAME}" "$USER_VERSION_FILE" "$USER_SOURCE_FILE" \
    "$USER_INSTALLED_AT_FILE" "$USER_PREFIX" "$USER_ICONS_DIR" "$USER_ICON_APP" "$USER_ICON_APP_SVG" \
    "$USER_ICON_ACTIVE" "$USER_ICON_ACTIVE_SVG" "$USER_ICON_UPDATE" "$USER_ICON_UPDATE_SVG" \
    "$USER_ICON_CUSTOM_FLAG" "$USER_ICON" "$USER_ICON_SVG" "$USER_MAINT" "" \
    "$USER_BIN" "$USER_DESKTOP" "${USER_HOME}/.local/share/applications" "${USER_HOME}/.local/share/icons/hicolor" "user"
  owner_fix "$USER_PREFIX"
}

refresh_icon_user() {
  detect_user_paths
  refresh_icon_common "${USER_PREFIX}/${APPIMAGE_NAME}" "$USER_VERSION_FILE" "$USER_ICONS_DIR" \
    "$USER_ICON_ACTIVE" "$USER_ICON_ACTIVE_SVG" "$USER_ICON_UPDATE" "$USER_ICON_UPDATE_SVG" \
    "$USER_ICON_APP" "$USER_BIN" "$USER_DESKTOP" "${USER_HOME}/.local/share/applications" "${USER_HOME}/.local/share/icons/hicolor"
}

needs_update_user() {
  detect_user_paths
  update_available "${USER_PREFIX}/${APPIMAGE_NAME}" "$USER_VERSION_FILE"
}

print_version_status() {
  local app_path="$1"
  local version_file="$2"
  local bin_path="$3"

  local current=""
  current="$(installed_version "$app_path" "$version_file" || true)"
  discover_latest_version || true

  echo "Installed: ${current:-unknown}"
  echo "Latest   : ${LATEST_VERSION:-unknown}"
  echo "AppImage : $app_path"
  echo "Wrapper  : $bin_path"

  if [[ -n "$current" && -n "$LATEST_VERSION" ]]; then
    if version_ge "$current" "$LATEST_VERSION"; then
      echo "Status   : current"
    else
      echo "Status   : update available"
    fi
  else
    echo "Status   : cannot compare"
  fi
}

verify_install() {
  local bin_path="$1"
  local app_path="$2"
  local version_file="$3"

  echo
  echo "===============================================================================" 
  echo "Cursor Gentoo v3 installer complete"
  echo
  print_version_status "$app_path" "$version_file" "$bin_path" || true
  echo
  echo "Quick checks:"
  echo "  $bin_path --version"
  echo "  $bin_path"
  echo
  echo "Run again any time:"
  echo "  sudo ./install-cursor-gentoo-v3.sh"
  echo
  echo "Force update:"
  echo "  FORCE_UPDATE=YES sudo ./install-cursor-gentoo-v3.sh"
  echo
  echo "Local AppImage fallback:"
  echo "  LOCAL_APPIMAGE=/path/to/Cursor.AppImage sudo ./install-cursor-gentoo-v3.sh"
  echo
  echo "Auto-update on launch: enabled (disable with CURSOR_AUTO_UPDATE=NO)"
  echo "Local icons: edit files under the icons/ directory beside the AppImage."
  echo "  Normal icon : .../icons/cursor.png"
  echo "  Update badge : .../icons/cursor-update.png (shown when an update is available)"
  echo "  Keep custom  : touch .../icons/.customized after editing cursor.png"
  echo "==============================================================================="
}

main() {
  case "$ACTION" in
    install|update)
      if [[ "$INSTALL_SCOPE" == "system" ]]; then
        install_system
        verify_install "$SYSTEM_BIN" "${SYSTEM_PREFIX}/${APPIMAGE_NAME}" "$SYSTEM_VERSION_FILE"
      elif [[ "$INSTALL_SCOPE" == "user" ]]; then
        install_user
        verify_install "$USER_BIN" "${USER_PREFIX}/${APPIMAGE_NAME}" "$USER_VERSION_FILE"
      else
        die "INSTALL_SCOPE must be system or user."
      fi
      ;;
    status|version|check)
      if [[ "$INSTALL_SCOPE" == "system" ]]; then
        print_version_status "$SYSTEM_PREFIX/$APPIMAGE_NAME" "$SYSTEM_VERSION_FILE" "$SYSTEM_BIN"
      else
        detect_user_paths
        print_version_status "$USER_PREFIX/$APPIMAGE_NAME" "$USER_VERSION_FILE" "$USER_BIN"
      fi
      ;;
    uninstall|remove)
      if [[ "$INSTALL_SCOPE" == "system" ]]; then
        uninstall_system
      else
        uninstall_user
      fi
      ;;
    launch-update)
      if [[ "$INSTALL_SCOPE" == "system" ]]; then
        launch_update_system
      elif [[ "$INSTALL_SCOPE" == "user" ]]; then
        launch_update_user
      else
        die "INSTALL_SCOPE must be system or user."
      fi
      ;;
    refresh-icon)
      if [[ "$INSTALL_SCOPE" == "system" ]]; then
        refresh_icon_system
      elif [[ "$INSTALL_SCOPE" == "user" ]]; then
        refresh_icon_user
      else
        die "INSTALL_SCOPE must be system or user."
      fi
      ;;
    needs-update)
      if [[ "$INSTALL_SCOPE" == "system" ]]; then
        needs_update_system && exit 0
        exit 1
      elif [[ "$INSTALL_SCOPE" == "user" ]]; then
        needs_update_user && exit 0
        exit 1
      else
        die "INSTALL_SCOPE must be system or user."
      fi
      ;;
    *)
      die "Unknown action: $ACTION. Use install, update, status, launch-update, refresh-icon, needs-update, or uninstall."
      ;;
  esac
}

main "$@"
