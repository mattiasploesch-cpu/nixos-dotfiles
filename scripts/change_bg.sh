#!/usr/bin/env bash
# change_bg - Wallpaper-Picker (fzf) fuer X11 und Wayland
#
#   X11      : xwallpaper (Block in der Nix-Config, Markersektion)
#   Wayland  : DMS/Dux Shell per `dms ipc call wallpaper set <datei>`,
#              sonst awww, sonst swww
#
# Die Auswahl liegt immer in ${XDG_STATE_HOME:-~/.local/share}/change_bg/current
# und wird beim Login von change_bg-restore gesetzt.
set -euo pipefail

manifest="${CHANGE_BG_MANIFEST:-}"
config_file="${CHANGE_BG_CONFIG:-${CHANGE_BG_DEFAULT_CONFIG:-/etc/nixos/configuration.nix}}"
preview_cmd="${CHANGE_BG_PREVIEW:?CHANGE_BG_PREVIEW ist nicht gesetzt}"
custom_dir="${XDG_DATA_HOME:-$HOME/.local/share}/change_bg/custom"

if ! command -v fzf >/dev/null 2>&1; then
  echo "fzf ist nicht im PATH." >&2
  exit 1
fi

tmpdir=$(mktemp -d)

# Ohne vorgegebenes Manifest werden die Sammlungen aus
# $CHANGE_BG_WALLPAPER_DIR gelesen (ein Ordner pro Sammlung, z. B.
# /mnt/niklas/wallpapers/rosepine-walls).
if [ -z "$manifest" ]; then
  manifest="$tmpdir/sources.tsv"
  wallpaper_dir="${CHANGE_BG_WALLPAPER_DIR:-/mnt/niklas/wallpapers}"
  : > "$manifest"
  if [ -d "$wallpaper_dir" ]; then
    while IFS= read -r d; do
      [ -d "$d" ] || continue
      printf '%s\t%s\n' "$(basename "$d")" "$d" >> "$manifest"
    done < <(find "$wallpaper_dir" -mindepth 1 -maxdepth 1 -type d ! -name '.*' | sort)
  fi
  if [ ! -s "$manifest" ]; then
    echo "Keine Wallpaper-Sammlungen in $wallpaper_dir gefunden." >&2
    exit 1
  fi
fi
ueberzug_pidfile="$tmpdir/ueberzug.pid"
ueberzug_launcher_pid=""
CHANGE_BG_PREVIEW_LOG="${CHANGE_BG_PREVIEW_LOG:-/tmp/change_bg_preview.log}"
export CHANGE_BG_PREVIEW_LOG
preview_log="$CHANGE_BG_PREVIEW_LOG"
: >"$preview_log" 2>/dev/null || true
CHANGE_BG_UEBERZUG_SOCKET="${CHANGE_BG_UEBERZUG_SOCKET:-}"
export CHANGE_BG_UEBERZUG_SOCKET

PICK_KIND=""
PICK_NAME=""
PICK_PATH=""
PICK_FILE=""
PICK_REL=""

cleanup() {
  if [ -n "${CHANGE_BG_UEBERZUG_SOCKET:-}" ] && [ -S "$CHANGE_BG_UEBERZUG_SOCKET" ]; then
    ueberzugpp cmd -s "$CHANGE_BG_UEBERZUG_SOCKET" -a remove -i change_bg_preview >/dev/null 2>&1 || true
  fi
  if [ -n "${ueberzug_launcher_pid:-}" ]; then
    kill "$ueberzug_launcher_pid" >/dev/null 2>&1 || true
    wait "$ueberzug_launcher_pid" 2>/dev/null || true
  fi
  rm -rf "$tmpdir"
}
trap cleanup EXIT

start_preview_daemon() {
  if [ -n "${CHANGE_BG_UEBERZUG_SOCKET:-}" ]; then
    return 0
  fi
  # ueberzugpp layer gibt es nur fuer X11. Unter Wayland uebernimmt
  # change_bg_preview (chafa) die Vorschau im fzf-Pane.
  if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    echo "ueberzugpp: Wayland, Vorschau via change_bg_preview" >>"$preview_log"
    return 0
  fi
  if [ -z "${DISPLAY:-}" ] || [ ! -t 1 ]; then
    echo "ueberzugpp: kein DISPLAY oder kein Terminal" >>"$preview_log"
    return 0
  fi
  if ! command -v ueberzugpp >/dev/null 2>&1; then
    echo "ueberzugpp: nicht im PATH" >>"$preview_log"
    return 0
  fi

  ueberzugpp layer --output x11 --no-stdin --silent --pid-file "$ueberzug_pidfile" &
  ueberzug_launcher_pid=$!

  for _ in $(seq 1 60); do
    [ -s "$ueberzug_pidfile" ] && break
    sleep 0.05
  done
  if [ ! -s "$ueberzug_pidfile" ]; then
    echo "ueberzugpp: layer beendet, keine PID-Datei" >>"$preview_log"
    return 0
  fi

  local pid sock
  pid=$(cat "$ueberzug_pidfile")
  for sock in \
    "${TMPDIR:-/tmp}/ueberzugpp-$pid.socket" \
    "/tmp/ueberzugpp-$pid.socket" \
    "${XDG_RUNTIME_DIR:-/tmp}/ueberzugpp-$pid.socket"; do
    if [ -S "$sock" ]; then
      CHANGE_BG_UEBERZUG_SOCKET="$sock"
      export CHANGE_BG_UEBERZUG_SOCKET
      echo "ueberzugpp: socket $sock" >>"$preview_log"
      return 0
    fi
  done
  echo "ueberzugpp: keine Socket-Datei zu pid $pid" >>"$preview_log"
}

pick_package() {
  local entries="$tmpdir/packages"
  local name path line kind label rest

  : > "$entries"
  printf 'CUSTOM\t＋ Eigenes Bild (URL/Pfad)\0' >> "$entries"
  while IFS=$'\t' read -r name path; do
    [ -n "$name" ] || continue
    printf 'PKG\t%s\t%s\0' "$name" "$path" >> "$entries"
  done < "$manifest"

  if ! fzf --read0 --print0 --delimiter=$'\t' --with-nth=2 \
      --height=80% --reverse --border \
      --prompt='Wallpaper-Paket > ' \
      --header='Enter: öffnen · Esc: abbrechen' \
      < "$entries" > "$tmpdir/selection"; then
    PICK_KIND="cancel"
    return 1
  fi

  IFS= read -r -d '' line < "$tmpdir/selection" || true
  IFS=$'\t' read -r kind label rest <<< "$line"
  case "$kind" in
    CUSTOM)
      PICK_KIND="custom"
      return 0
      ;;
    PKG)
      PICK_KIND="pkg"
      PICK_NAME="$label"
      PICK_PATH="$rest"
      return 0
      ;;
    *)
      PICK_KIND="cancel"
      return 1
      ;;
  esac
}

pick_file_from_dir() {
  local dir="$1"
  local list="$tmpdir/custom-list"
  local sel name path

  find "$dir" -mindepth 1 -maxdepth 1 -type f ! -name '.*' \
    \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \
       -o -iname '*.webp' -o -iname '*.gif' -o -iname '*.bmp' \
       -o -iname '*.avif' -o -iname '*.tif' -o -iname '*.tiff' \) \
    -printf '%f\t%p\0' | sort -z > "$list"

  if [ ! -s "$list" ]; then
    echo "Keine Bilder in $dir gefunden." >&2
    return 1
  fi

  if ! fzf --read0 --print0 --delimiter=$'\t' --with-nth=1 \
      --height=80% --reverse --border \
      --prompt='Bild > ' \
      --header='Enter: wählen · ctrl-o: in voller Auflösung öffnen' \
      --preview="$preview_cmd {2}" \
      --preview-window='right,65%,border-left' \
      --bind 'ctrl-o:execute-silent(nohup nsxiv {2} >/dev/null 2>&1 &)' \
      < "$list" > "$tmpdir/custom-sel"; then
    return 1
  fi

  IFS= read -r -d '' sel < "$tmpdir/custom-sel" || true
  IFS=$'\t' read -r name path <<< "$sel"
  [ -n "$path" ] || return 1
  printf '%s\n' "$path"
}

add_custom() {
  local input src name_hint hash base dest
  local tmpimg="$tmpdir/download"

  printf 'URL oder Pfad: ' >&2
  IFS= read -r input || return 1
  input="${input#"${input%%[![:space:]]*}"}"
  input="${input%"${input##*[![:space:]]}"}"
  [ -n "$input" ] || return 1

  if [[ "$input" =~ ^https?:// ]]; then
    if [[ "$input" =~ ^https://github\.com/([^/]+)/([^/]+)/blob/([^/]+)/(.+)$ ]]; then
      input="https://raw.githubusercontent.com/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/${BASH_REMATCH[3]}/${BASH_REMATCH[4]}"
    elif [[ "$input" =~ ^https://github\.com/([^/]+)/([^/]+)/raw/([^/]+)/(.+)$ ]]; then
      input="https://raw.githubusercontent.com/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/${BASH_REMATCH[3]}/${BASH_REMATCH[4]}"
    fi

    if ! curl -fsSL --retry 2 --max-time 60 -o "$tmpimg" "$input"; then
      echo "Download fehlgeschlagen: $input" >&2
      return 1
    fi
    src="$tmpimg"
    name_hint=$(basename "${input%%\?*}")
  else
    input="${input/#\~/$HOME}"
    input=$(realpath -m -- "$input")
    if [ -d "$input" ]; then
      src=$(pick_file_from_dir "$input") || return 1
      name_hint=$(basename "$src")
    elif [ -f "$input" ]; then
      src="$input"
      name_hint=$(basename "$src")
    else
      echo "Pfad nicht gefunden: $input" >&2
      return 1
    fi
  fi

  if ! magick identify "${src}[0]" >/dev/null 2>&1; then
    echo "Das ist keine lesbare Bilddatei: $input" >&2
    echo "Bei GitHub bitte eine Raw- oder Blob-URL zu einer Bilddatei verwenden." >&2
    return 1
  fi

  mkdir -p "$custom_dir"
  hash=$(printf '%s' "$input" | sha256sum | cut -c1-8)
  base="${name_hint%.*}"
  base=$(printf '%s' "$base" | tr -cs 'A-Za-z0-9._-' '_' | sed -e 's/^_*//' -e 's/_*$//')
  [ -n "$base" ] || base="custom"
  dest="$custom_dir/${base}-${hash}.jpg"

  if ! magick "${src}[0]" -auto-orient -background black -alpha remove -alpha off \
      -quality 95 "jpeg:$dest"; then
    echo "Konvertierung nach JPEG fehlgeschlagen." >&2
    return 1
  fi

  PICK_FILE="$dest"
  return 0
}

pick_image() {
  local root="$1"
  local pkg_name="$2"
  local current="$root"
  local entries="$tmpdir/entries"
  local d f line kind label path rel header

  while true; do
    : > "$entries"
    printf 'ROOT\t⬅ Zur Paketauswahl\0' >> "$entries"
    printf 'CUSTOM\t＋ Eigenes Bild (URL/Pfad)\0' >> "$entries"
    if [ "$current" != "$root" ]; then
      printf 'PARENT\t⬆ Übergeordneter Ordner\0' >> "$entries"
    fi

    while IFS= read -r -d '' d; do
      printf 'DIR\t[dir] %s/\t%s\0' "$(basename "$d")" "$d" >> "$entries"
    done < <(find "$current" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -print0 | sort -z)

    while IFS= read -r -d '' f; do
      printf 'FILE\t[img] %s\t%s\0' "$(basename "$f")" "$f" >> "$entries"
    done < <(find "$current" -mindepth 1 -maxdepth 1 -type f ! -name '.*' \
      \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \
         -o -iname '*.webp' -o -iname '*.gif' -o -iname '*.bmp' \
         -o -iname '*.avif' -o -iname '*.tif' -o -iname '*.tiff' \) \
      -print0 | sort -z)

    rel="${current#"$root"}"
    [ -n "$rel" ] || rel="/"
    header="Paket: $pkg_name · Ordner: $rel"

    if ! fzf --read0 --print0 --delimiter=$'\t' --with-nth=2 \
        --height=90% --reverse --border \
        --prompt='Wallpaper > ' \
        --header="$header" \
        --preview="$preview_cmd {3}" \
        --preview-window='right,65%,border-left' \
        --bind 'ctrl-o:execute-silent(nohup nsxiv {3} >/dev/null 2>&1 &)' \
        < "$entries" > "$tmpdir/selection"; then
      PICK_KIND="cancel"
      return 1
    fi

    IFS= read -r -d '' line < "$tmpdir/selection" || true
    IFS=$'\t' read -r kind label path <<< "$line"
    case "$kind" in
      ROOT)
        PICK_KIND="root"
        return 0
        ;;
      PARENT)
        if [ "$current" != "$root" ]; then
          current=$(dirname "$current")
          [ "$current" -ef "$root" ] && current="$root"
        fi
        ;;
      CUSTOM)
        if add_custom; then
          PICK_KIND="custom"
          return 0
        fi
        ;;
      DIR)
        current="$path"
        ;;
      FILE)
        PICK_KIND="file"
        PICK_FILE="$path"
        PICK_REL="${path#"$root"/}"
        return 0
        ;;
      *)
        PICK_KIND="cancel"
        return 1
        ;;
    esac
  done
}

# Wayland-Wallpaper setzen. Reihenfolge:
#   1. DMS (Dux Shell) - rendert selbst, Lock-Screen/Blur passen dazu
#   2. awww (Nachfolger von swww)
#   3. swww (aeltere Systeme)
# Rueckgabe 0 = gesetzt, 1 = nichts erreichbar.
set_wallpaper_wayland() {
  local file="$1"

  # 1) Dux Shell: Shell zeichnet das Hintergrundbild, Auswahl bleibt dort
  #    gespeichert (wird auch fuer den Sperrbildschirm genutzt).
  if command -v dms >/dev/null 2>&1 \
     && dms ipc call wallpaper set "$file" >/dev/null 2>&1; then
    return 0
  fi

  # 2/3) Klassischer Layer-Daemon.
  local daemon
  for daemon in awww swww; do
    if command -v "$daemon" >/dev/null 2>&1 \
       && "$daemon" query >/dev/null 2>&1; then
      "$daemon" img --transition-type any --transition-duration 1 "$file" >/dev/null 2>&1 \
        && return 0
    fi
  done

  return 1
}

# Setzt das Wallpaper sofort in der laufenden Sitzung (ohne Rebuild/Login).
apply_live() {
  local file="$1"
  [ -n "$file" ] || return 0

  # Auswahl merken: Hyprland setzt sie beim Login per change_bg-restore.
  local state_dir="${XDG_STATE_HOME:-$HOME/.local/share}/change_bg"
  mkdir -p "$state_dir" 2>/dev/null || true
  printf '%s\n' "$file" > "$state_dir/current" 2>/dev/null || true

  if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    if ! set_wallpaper_wayland "$file"; then
      echo "Hinweis: DMS/awww nicht erreichbar, Wallpaper nur gespeichert." >&2
    fi
    return 0
  fi
  if [ -z "${DISPLAY:-}" ]; then
    echo "Hinweis: DISPLAY ist nicht gesetzt, Wallpaper wird nur gespeichert." >&2
    return 0
  fi
  if ! xwallpaper --zoom "$file"; then
    echo "Hinweis: Wallpaper konnte nicht sofort gesetzt werden: $file" >&2
  fi
  return 0
}

# Ersetzt den change_bg-Markerblock in $config_file durch $block.
apply_block() {
  local block="$1"
  local tmp_final="$tmpdir/config.new"

  if ! grep -q '# >>> change_bg >>>' "$config_file" \
     || ! grep -q '# <<< change_bg <<<' "$config_file"; then
    echo "Fehler: change_bg-Marker in $config_file fehlen." >&2
    return 1
  fi

  awk -v sblock="$block" '
    /# >>> change_bg >>>/ {
      while ((getline line < sblock) > 0) print line
      close(sblock)
      skip = 1
      next
    }
    /# <<< change_bg <<</ { skip = 0; next }
    !skip { print }
  ' "$config_file" > "$tmp_final" || return 1

  if [ -w "$config_file" ]; then
    cat "$tmp_final" > "$config_file"
  else
    echo "Schreibe $config_file (sudo)..." >&2
    sudo cp "$tmp_final" "$config_file"
  fi
}

write_config_custom() {
  local file="$1"
  local file_escaped block="$tmpdir/block"

  # Wayland: keine Nix-Config mehr anfassen. Die Auswahl steht im State-File
  # (~/.local/share/change_bg/current) und wird beim Login von
  # change_bg-restore gesetzt - das gilt fuer alle drei Wege (DMS/awww/X11).
  if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    return 0
  fi

  # ${pkgs.…} im Block MUSS unescaped bleiben, damit Nix es beim Einlesen
  # von proconf.nix interpoliert; nur Backslash und Anfuehrungszeichen maskieren.
  file_escaped=$(printf '%s' "$file" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')

  cat > "$block" <<EOF
      # >>> change_bg >>>
      # change_bg: custom $file
      (sleep 2; \${pkgs.xwallpaper}/bin/xwallpaper --zoom "$file_escaped") &
      # <<< change_bg <<<
EOF

  apply_block "$block"
}

print_summary() {
  local label="$1"
  local detail="$2"
  local saved="$3"

  printf '\nAuswahl:   %s\n' "$label"
  printf 'Wallpaper: %s\n' "$detail"
  if [ "$saved" = "yes" ]; then
    printf 'Gespeichert: %s (gilt beim naechsten Session-Start)\n' "$config_file"
  else
    printf 'Nicht gespeichert: %s konnte nicht geschrieben werden.\n' "$config_file"
  fi
  printf 'Das Wallpaper ist sofort aktiv.\n'
}

start_preview_daemon

while true; do
  if ! pick_package; then
    exit 0
  fi

  case "$PICK_KIND" in
    custom)
      if add_custom; then
        apply_live "$PICK_FILE"
        if write_config_custom "$PICK_FILE"; then
          print_summary "Eigenes Bild" "$PICK_FILE" "yes"
        else
          print_summary "Eigenes Bild" "$PICK_FILE" "no"
        fi
        exit 0
      fi
      ;;
    pkg)
      pkg_name="$PICK_NAME"
      pkg_path="$PICK_PATH"

      while true; do
        if ! pick_image "$pkg_path" "$pkg_name"; then
          exit 0
        fi

        case "$PICK_KIND" in
          root)
            break
            ;;
          custom)
            apply_live "$PICK_FILE"
            if write_config_custom "$PICK_FILE"; then
              print_summary "Eigenes Bild" "$PICK_FILE" "yes"
            else
              print_summary "Eigenes Bild" "$PICK_FILE" "no"
            fi
            exit 0
            ;;
          file)
            if ! magick identify "${PICK_FILE}[0]" >/dev/null 2>&1; then
              echo "Bild kann nicht gelesen werden: $PICK_FILE" >&2
              continue
            fi
            apply_live "$pkg_path/$PICK_REL"
            if write_config_custom "$pkg_path/$PICK_REL"; then
              print_summary "$pkg_name" "$PICK_REL" "yes"
            else
              print_summary "$pkg_name" "$PICK_REL" "no"
            fi
            exit 0
            ;;
        esac
      done
      ;;
  esac
done
