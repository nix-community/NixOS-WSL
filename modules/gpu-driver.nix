{ config, lib, ... }:
with lib;

let
  wslDriverDir = "/usr/lib/wsl";
  cfg = config.wsl;
in

{
  imports = [
    (mkRemovedOptionModule ["wsl" "wslLib"] "")
    (mkRemovedOptionModule ["wsl" "wslLibExtraLinks"] "")
  ];

  options.wsl = {
    useWindowsDriver = mkEnableOption "OpenGL driver from the Windows host";
  };

  # config = mkIf (cfg.enable && cfg.useWindowsDriver) {
  config = mkIf cfg.enable {
    hardware.graphics.enable = true;

    # Drop the original tmpfiles rule for the static GPU driver built in a derivation
    systemd.tmpfiles.settings.graphics-driver."/run/opengl-driver" = lib.mkForce {};

    systemd.services."setup-gpu-driver" =
      let
        driverSources = flatten [
          config.hardware.graphics.package
          wslDriverDir
          config.hardware.graphics.extraPackages
        ];
      in
      {
        serviceConfig.Type = "oneshot";
        wantedBy = [ "basic.target" ];
        script = ''
          BASE_DIR="/run/opengl-driver"
          n=0
          until ! [[ -e "''${BASE_DIR}.''${n}" ]]; do
            ((n++))
          done
          STAGING_DIR="''${BASE_DIR}.''${n}"

          mkdir -p "''$STAGING_DIR"
          ${concatStringsSep "\n"
            (map
              (pkg: "cp -vrLs '${pkg}/.' \"\${STAGING_DIR}\"")
              driverSources
            )
          }

          ln -sTf "''$STAGING_DIR" /run/opengl-driver
        '';
      };
  };


#   hardware.graphics = {
#     enable = true; # Enable GPU acceleration
#
#     extraPackages = mkIf cfg.useWindowsDriver [ cfg.wslLib ];
#   };

  # /usr/lib/wsl/lib

}
