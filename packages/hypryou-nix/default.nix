{ nixpkgsArchive
, mesaArchive
, hypryouArchive
, astalArchive
, mesaBlitPatch
}:
let
  system = "aarch64-linux";
  unpack = archive: builtins.fetchTarball "file://${archive}";
  nixpkgs = builtins.getFlake "tarball+file://${nixpkgsArchive}";

  upstreamAstal = unpack astalArchive;
  astal = (import "${upstreamAstal}/flake.nix").outputs {
    self = astal // { outPath = upstreamAstal; };
    inherit nixpkgs;
  };

  basePkgs = nixpkgs.legacyPackages.${system};
  pkgs = basePkgs.extend (_: _: {
    astal = astal.packages.${system};
  });

  # Patched Mesa 26.3.1 with upstream MR !45483 (Freedreno A512 2D blit fix)
  mesa = basePkgs.mesa.overrideAttrs (old: {
    version = "26.3.1";
    src = mesaArchive;
    patches = (old.patches or []) ++ [ mesaBlitPatch ];
  });

  upstreamHyprYou = unpack hypryouArchive;
  upstream = (import "${upstreamHyprYou}/flake.nix").outputs {
    self = { outPath = upstreamHyprYou; shortRev = "651c69f"; };
    nixpkgs = nixpkgs // { legacyPackages = { ${system} = pkgs; }; };
  };

  hypryouPatches = [
    ./patches/hypryou-clover-session.patch
    ./patches/hypryou-clover-rotation.patch
    ./patches/hypryou-clover-brightness.patch
    ./patches/hypryou-clover-notification-led.patch
    ./patches/hypryou-clover-network.patch
    ./patches/hypryou-clover-css.patch
    ./patches/hypryou-clover-lock.patch
    ./patches/hypryou-clover-idle-suspend.patch
    ./patches/hypryou-clover-power-settings.patch
    ./patches/hypryou-clover-bluetooth.patch
    ./patches/hypryou-clover-cpu-info.patch
  ];

  hypryou = upstream.packages.${system}.hypryou.overrideAttrs (old: {
    patches = (old.patches or []) ++ hypryouPatches;
    postPatch = old.postPatch + ''
      cp ${./clover_auto_brightness.py} hypryou/src/services/clover_auto_brightness.py
      substituteInPlace hypryou-assets/hyprland/autostart.lua \
        --replace-fail "$out/lib/hypryou/assets/hyprland/scripts/xdg.sh" \
                       "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE" \
        --replace-fail /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1 \
                       "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1" \
        --replace-fail '"wl-paste --watch cliphist store"' \
                       '"${pkgs.wl-clipboard}/bin/wl-paste --watch ${pkgs.cliphist}/bin/cliphist store"' \
        --replace-fail '"hyprsunset"' '"${pkgs.hyprsunset}/bin/hyprsunset"' \
        --replace-fail '"hypryou-start"' "\"$out/bin/hypryou-start\""
    '';
    postInstall = (old.postInstall or "") + ''
      mkdir -p "$out/etc/fonts"
      cat > "$out/etc/fonts/hypryou.conf" <<EOF
      <?xml version="1.0"?>
      <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
      <fontconfig>
        <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
        <dir>$out/share/fonts</dir>
        <dir>${pkgs.material-symbols}/share/fonts</dir>
      </fontconfig>
      EOF
    '';
    preFixup = old.preFixup + ''
      gappsWrapperArgs+=(
        --set FONTCONFIG_FILE "$out/etc/fonts/hypryou.conf"
        --set-default GSK_RENDERER gl
      )
    '';
  });
in
{
  hyprland = pkgs.hyprland.out;
  inherit mesa hypryou;
}
