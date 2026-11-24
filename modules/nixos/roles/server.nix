{ config, lib, pkgs, ... }:

# Use the latest ZFS-compatible kernel
let
  zfsCompatibleKernelPackages = lib.filterAttrs
    (
      name: kernelPackages:
        (builtins.match "linux_[0-9]+_[0-9]+" name) != null
        && (builtins.tryEval kernelPackages).success
        && (!kernelPackages.${config.boot.zfs.package.kernelModuleAttribute}.meta.broken)
    )
    pkgs.linuxKernel.packages;
  latestKernelPackage = lib.last (
    lib.sort (a: b: (lib.versionOlder a.kernel.version b.kernel.version)) (
      builtins.attrValues zfsCompatibleKernelPackages
    )
  );

  duckdnsDomains = [ "daraghhollman" "dail-leargas" ];
in
{
  imports = [
    ../self-hosted/transmission-openvpn.nix
    ../self-hosted/bepi-region-predictions.nix
    ../self-hosted/dail-leargas.nix
    ../self-hosted/goaccess.nix
    ../self-hosted/bookorbit.nix
    ../roles/media/audiobookshelf.nix
  ];

  # Note this might jump back and forth as kernels are added or removed.
  boot.kernelPackages = latestKernelPackage;

  # ZFS Setup
  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.forceImportRoot = false;

  # DuckDNS
  age.secrets.duckdns-token = {
    file = ../../../secrets/duckdns-token.age;
    mode = "0400";
    owner = "root";
  };
  age.secrets.paperless-key = {
    file = ../../../secrets/paperless-key.age;
    mode = "0400";
    owner = "paperless";
  };
  age.secrets.paperless-admin-password = {
    file = ../../../secrets/paperless-admin-password.age;
    mode = "0400";
    owner = "paperless";
  };

  # Cron to update ip for DuckDNS
  systemd.services.duckdns = {
    description = "DuckDNS IP updater";
    after = [ "network-online.target" "agenix.service" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "duckdns-update" ''
        TOKEN=$(cat ${config.age.secrets.duckdns-token.path})
        DOMAINS="${lib.concatStringsSep "," duckdnsDomains}"
        ${pkgs.curl}/bin/curl -fsS \
          "https://www.duckdns.org/update?domains=$DOMAINS&token=$TOKEN&ip=" \
          -o /tmp/duckdns.log
        cat /tmp/duckdns.log
      '';
    };
  };

  systemd.timers.duckdns = {
    description = "DuckDNS IP updater timer";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "5min";
      Unit = "duckdns.service";
    };
  };

  # Caddy reverse proxy
  services.caddy = {
    enable = true;

    virtualHosts = {
      "https://daraghhollman.duckdns.org" = {
        extraConfig = ''
          redir https://daraghhollman.github.io permanent
        '';
      };
      "immich.daraghhollman.duckdns.org" = {
        extraConfig = ''
          reverse_proxy localhost:2283
        '';
      };
      "jellyfin.daraghhollman.duckdns.org" = {
        extraConfig = ''
          reverse_proxy localhost:8096
        '';
      };
      "paperless.daraghhollman.duckdns.org" = {
        extraConfig = ''
          header {
            Strict-Transport-Security "max-age=31536000; includeSubDomains; preload"
            X-Content-Type-Options "nosniff"
            X-Frame-Options "SAMEORIGIN"
            Referrer-Policy "strict-origin-when-cross-origin"
            Permissions-Policy "geolocation=(), microphone=(), camera=()"
            -Server
          }
          reverse_proxy localhost:${toString config.services.paperless.port}
        '';
      };
    };
  };

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ 80 443 8096 ];
  };


  # Immich
  services.immich = {
    enable = true;
    port = 2283;
    host = "0.0.0.0";
    openFirewall = true;
    mediaLocation = "/mnt/media/immich";
  };

  services.paperless = {
    enable = true;
    port = 28981;
    address = "127.0.0.1";
    dataDir = "/mnt/media/paperless/data";
    mediaDir = "/mnt/media/paperless/media";
    consumptionDir = "/mnt/media/paperless/consume";

    passwordFile = config.age.secrets.paperless-admin-password.path;

    settings = {
      PAPERLESS_SECRET_KEY_FILE = config.age.secrets.paperless-key.path;
      PAPERLESS_URL = "https://paperless.daraghhollman.duckdns.org";
      PAPERLESS_CSRF_TRUSTED_ORIGINS = "https://paperless.daraghhollman.duckdns.org";
      PAPERLESS_ALLOWED_HOSTS = "paperless.daraghhollman.duckdns.org,localhost,127.0.0.1";
      PAPERLESS_SESSION_COOKIE_SECURE = true;
      PAPERLESS_CSRF_COOKIE_SECURE = true;
      PAPERLESS_OCR_LANGUAGE = "eng";
      PAPERLESS_FILENAME_FORMAT = "{created_year}/{correspondent}/{title}";
      PAPERLESS_ACCOUNT_LOGIN_ATTEMPTS_LIMIT = 5;
    };
  };

  services.jellyfin = {
    enable = true;
  };

  # Backup crons
  services.cron = {
    enable = true;
    systemCronJobs = [
      "0 0 * * * daragh /home/daragh/scripts/manual-backup /mnt/data/backups/kepler-live /mnt/data/backups/kepler-archive > /mnt/data/backups/kepler-archive/log"
    ];
  };
}
