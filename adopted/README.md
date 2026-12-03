# adopted

Hier liegen Configs, die vorher lokal im Home lagen und jetzt aus diesem Repo
verlinkt werden.

Struktur (von `modules/desktop/adopted.nix` gelesen):

| Ordner | wird verlinkt nach |
| --- | --- |
| `config/<name>` | `~/.config/<name>` |
| `local-share/<name>` | `~/.local/share/<name>` |
| `var-app/<name>` | `~/.var/app/<name>` |

Aufnehmen: `/etc/nixos/scripts/adopt-config.sh <name>` (sucht in allen drei
Orten), dann committen und `nrs`.
