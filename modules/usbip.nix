{ config, lib, pkgs, ... }:

let
  usbipd-win-auto-attach = pkgs.substitute {
    src = pkgs.fetchurl {
      url = "https://raw.githubusercontent.com/dorssel/usbipd-win/v4.2.0/Usbipd/WSL/auto-attach.sh";
      hash = "sha256-AiXbRWwOy48mxQxxpWPtog7AAwL3mU3ZSHxrVuVk8/s=";
    };
    substitutions = [
      "--replace"
      "./usbip"
      "usbip"
    ];
  };

  attachByVidPidScript = pkgs.writeShellApplication {
    name = "usbip-attach-by-vidpid";
    runtimeInputs = [
      pkgs.iproute2
      pkgs.linuxPackages.usbip
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
    ];
    text = ''
      vidpid="$1"
      ip="${cfg.snippetIpAddress}"
      state=""

      log() {
        echo "usbip-attach-by-vidpid: $*"
      }

      # Log only when the state changes, to keep the journal quiet while polling.
      set_state() {
        if [[ "$state" != "$1" ]]; then
          state="$1"
          log "$2"
        fi
      }

      # Returns 0 if a device with the VID:PID is attached on any vhci port.
      # The output is captured first, since grep -q exiting early would make
      # usbip fail with SIGPIPE under pipefail.
      is_attached() {
        local out
        out=$(usbip port 2>/dev/null) || return 1
        grep -qiF -- "($vidpid)" <<< "$out"
      }

      # Prints the current busid of the VID:PID on the remote host, or nothing
      # if it is not listed (not shared, host unreachable or already attached).
      find_busid() {
        local out
        out=$(usbip list -r "$ip" 2>/dev/null) || return 0
        awk -v v="($vidpid)" 'index(tolower($0), tolower(v)) { gsub(/:$/, "", $1); print $1; exit }' <<< "$out"
      }

      log "monitoring $vidpid on $ip"

      while true; do
        if is_attached; then
          set_state attached "$vidpid is attached"
          sleep 5
          continue
        fi

        if [[ "$state" == attached ]]; then
          set_state detached "$vidpid detached from $ip"
        fi

        busid=$(find_busid)
        if [[ -z "$busid" ]]; then
          set_state missing "$vidpid not found on $ip, waiting for it to appear"
          sleep 3
          continue
        fi

        log "attaching $vidpid (busid $busid) from $ip"
        if usbip attach --remote="$ip" --busid="$busid"; then
          # Give the kernel time to enumerate the device before checking again.
          sleep 2
        else
          set_state failed "attach of $vidpid failed, retrying"
          sleep 3
        fi
      done
    '';
  };

  cfg = config.wsl.usbip;
in
{
  options.wsl.usbip = {
    enable = lib.mkEnableOption "USB/IP integration";

    autoAttach = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ ];
      example = [ "4-1" ];
      description = "Auto attach devices with provided Bus IDs.";
    };

    autoAttachByVidPid = lib.mkOption {
      type = with lib.types; listOf (strMatching "[0-9a-fA-F]{4}:[0-9a-fA-F]{4}");
      default = [ ];
      example = [ "1050:0407" ];
      description = ''
        Auto attach devices with provided VID:PID pairs.
        Unlike `autoAttach`, which uses Bus IDs that change whenever a device is
        replugged, the VID:PID is stable. The device must still be shared with
        `usbipd attach` / `usbipd bind` on the Windows host.
      '';
    };

    snippetIpAddress = lib.mkOption {
      type = lib.types.str;
      default = "$(ip route list | sed -nE 's/(default)? via (.*) dev eth0 .*/\\2/p' | head -n1)";
      example = "127.0.0.1";
      description = ''
        This snippet is used to obtain the address of the Windows host where Usbipd is running.
        It can also be a plain IP address in case networkingMode=mirrored or wsl-vpnkit is used.
      '';
    };
  };

  config = lib.mkIf (config.wsl.enable && cfg.enable) {
    environment.systemPackages = [
      pkgs.linuxPackages.usbip
    ];

    services.udev.enable = true;

    wsl.extraBin = [
      { src = "${pkgs.coreutils}/bin/cat"; }
      { src = "${pkgs.coreutils}/bin/ls"; }
      { src = "${pkgs.kmod}/bin/modprobe"; }
    ];

    systemd = {
      targets.usbip = {
        description = "USBIP";
      };

      services."usbip-auto-attach@" = {
        description = "Auto attach device having busid %i with usbip";
        after = [ "network.target" ];
        partOf = [ "usbip.target" ];

        scriptArgs = "%i";
        path = with pkgs; [
          iproute2
          linuxPackages.usbip
        ];

        script = ''
          busid="$1"
          ip="${cfg.snippetIpAddress}"

          echo "Starting auto attach for busid $busid on $ip."
          # shellcheck disable=SC1091
          source ${usbipd-win-auto-attach} "$ip" "$busid"
        '';
      };

      services."usbip-auto-attach-vidpid@" = {
        description = "Auto attach device having VID:PID %i with usbip";
        after = [ "network.target" ];

        serviceConfig = {
          ExecStart = "${attachByVidPidScript}/bin/usbip-attach-by-vidpid %i";
          Restart = "on-failure";
          RestartSec = "3s";
        };
      };

      targets.multi-user.wants =
        map (busid: "usbip-auto-attach@${busid}.service") cfg.autoAttach
        ++ map (vidpid: "usbip-auto-attach-vidpid@${vidpid}.service") cfg.autoAttachByVidPid;
    };
  };
}
