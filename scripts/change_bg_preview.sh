#!/usr/bin/env bash
# Live-Vorschau für change_bg.
#
# Alacritty kann weder Sixel noch Kitty-Graphics. Echte Pixel gehen dort nur
# über ein X11-Overlay (ueberzugpp). ueberzugpp rechnet in Zeichenzellen; die
# Vorschau bekommt damit genau die Pixelgröße des Vorschaubereichs (bei 65%
# Breite je nach Fenster ~1000-1400 px) statt eines groben Blockrasters.
# chafa ist ausschließlich der letzte Ausweg.
set -euo pipefail

img="${1:-}"
cols="${FZF_PREVIEW_COLUMNS:-80}"
lines="${FZF_PREVIEW_LINES:-40}"
left="${FZF_PREVIEW_LEFT:-0}"
top="${FZF_PREVIEW_TOP:-0}"
sock="${CHANGE_BG_UEBERZUG_SOCKET:-}"
log="${CHANGE_BG_PREVIEW_LOG:-/tmp/change_bg_preview.log}"

note() {
  printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >>"$log" 2>/dev/null || true
}

remove_preview() {
  if [ -n "$sock" ] && [ -S "$sock" ]; then
    ueberzugpp cmd -s "$sock" -a remove -i change_bg_preview >/dev/null 2>&1 || true
  fi
}

if [ -z "$img" ] || [ ! -f "$img" ]; then
  remove_preview
  exit 0
fi

# 1. X11-Overlay: echte Pixel, volle Auflösung des Vorschaubereichs.
if [ -n "$sock" ] && [ -S "$sock" ]; then
  if ueberzugpp cmd -s "$sock" -a add -i change_bg_preview \
      -f "$img" -x "$left" -y "$top" \
      --max-width "$cols" --max-height "$lines" >/dev/null 2>&1; then
    note "ueberzugpp ${cols}x${lines} Zellen  $(basename "$img")"
    exit 0
  fi
  note "ueberzugpp add fehlgeschlagen  $img"
fi

# 2. Kitty/Ghostty: natives Grafikprotokoll, echtes Pixelbild.
if [ -n "${KITTY_WINDOW_ID:-}" ] && command -v kitty >/dev/null 2>&1; then
  if kitty +kitten icat --stdin no \
      --place "${cols}x${lines}@${left}x${top}" "$img" 2>/dev/null; then
    note "kitty icat  $(basename "$img")"
    exit 0
  fi
fi

# 3. chafa (Blockzeichen) - nur wenn kein Grafikausgang verfügbar ist.
note "chafa fallback ${cols}x${lines}  $img"
chafa --format symbols --size "${cols}x${lines}" "$img"
