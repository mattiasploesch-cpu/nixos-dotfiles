{ config, lib, pkgs, ... }:

let
  cfg = config.programs.changeBg;

  changeBgPreview = pkgs.writeShellApplication {
    name = "change_bg_preview";
    runtimeInputs = with pkgs; [
      chafa
      coreutils
      ueberzugpp
    ];
    text = builtins.readFile ../scripts/change_bg_preview.sh;
  };

  changeBg = pkgs.writeShellApplication {
    name = "change_bg";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      findutils
      fzf
      gawk
      gnugrep
      gnused
      imagemagick
      nsxiv
      perl
      swww
      ueberzugpp
      xwallpaper
    ];
    text = ''
      export CHANGE_BG_WALLPAPER_DIR="${cfg.wallpaperDir}"
      export CHANGE_BG_DEFAULT_CONFIG="${cfg.configFile}"
      export CHANGE_BG_PREVIEW="${changeBgPreview}/bin/change_bg_preview"
    '' + builtins.readFile ../scripts/change_bg.sh;
  };
in
{
  options.programs.changeBg = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install the change_bg wallpaper picker.";
    };

    wallpaperDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/niklas/wallpapers";
      description = ''
        Verzeichnis mit den Wallpaper-Sammlungen (ein Unterordner pro
        Sammlung). Liegt absichtlich ausserhalb des Nix-Stores, damit die
        Bilder nicht bei jedem Rebuild geladen oder kopiert werden.
      '';
    };

    configFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/nixos/configuration.nix";
      description = "NixOS configuration file containing the change_bg markers.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ changeBg ];
  };
}
