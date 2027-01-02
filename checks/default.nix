{ dot, inputs, pkgs }:
let
  inherit (dot) lib;
  stub = dot.machinesFrom ../private-stub;
  real = dot.machinesFrom inputs.private;
  evalHome = import ./home.nix { inherit inputs pkgs; };

  decided = name: failures:
    if failures == [ ] then pkgs.runCommand "check-${name}" { } "touch $out"
    else throw "check ${name} failed:\n${lib.concatMapStrings (f: "  - ${f}\n") failures}";

  optional = {
    private = [ "internalPanel" "dgpuPci" "softMixerNodes" "xwaylandPrimary" "infisical" "infisicalProjects" "workMacServer" "packages" "bedrock" "buildHost" "networkZones" "updateNotice" ];
    identity = [ "work" "tailnets" "buildHosts" ];
  };
  laptopWithout =
    let
      identity = import ../private-stub/identity.nix;
      entry = import ../private-stub/machines/stub-work-laptop.nix;
      drop = set: key:
        if set ? ${key} then removeAttrs set [ key ]
        else throw "the work laptop stub no longer sets ${key}, so removing it proves nothing";
      variant = name: identity: entry:
        lib.nameValuePair "stub-work-laptop-${name}" (dot.machineFrom identity name "stub-work-laptop, ${name}" entry);
    in
    lib.listToAttrs (
      map (key: variant "without-private-${key}" identity (entry // { private = drop entry.private key; })) optional.private
      ++ map (key: variant "without-identity-${key}" (drop identity key) entry) optional.identity);

  machineChecks = lib.mapAttrs'
    (name: m: lib.nameValuePair "machine-${name}" (pkgs.writeText "check-machine-${name}" (lib.concatMapStrings
      (system: "${builtins.unsafeDiscardStringContext system.drvPath}\n")
      ([ m.build ] ++ lib.optional (m.nixosConfiguration != null) m.nixosConfiguration.config.system.build.toplevel))))
    (stub // laptopWithout);

  keepOriginal = import ../modules/home/keep-original.nix { inherit pkgs; };

  fromSolutions = lib.concatMapAttrs
    (_: s: lib.optionalAttrs (s.checks != null)
      (s.checks (builtins.intersectAttrs (lib.functionArgs s.checks) { inherit pkgs inputs lib keepOriginal evalHome; })))
    dot.catalog.solutions;
in
fromSolutions // machineChecks // {
  resolver = decided "resolver" (import ./resolver.nix { inherit dot; });

  traits = decided "traits" (lib.concatLists (lib.mapAttrsToList
    (trait: t: map (value: "private-stub has no machine with ${trait} = ${builtins.toJSON value}")
      (lib.filter (value: !lib.any (m: lib.elem value (lib.toList m.traits.${trait})) (lib.attrValues stub)) t.values))
    dot.catalog.traits.schema));

  machines-are-data = decided "machines-are-data" (lib.mapAttrsToList
    (name: m: "machine ${name} has ${toString m.extraModules} extraModules. Move them into a solution.")
    (lib.filterAttrs (_: m: m.extraModules > 0) real));

  nixos-docker-isolation =
    let
      system = stub.stub-nixos.nixosConfiguration.config;
      ci = system.dotfiles.nixos.ciUser.name;
      owner = stub.stub-nixos.user.name;
      condition = system.systemd.user.services.docker.unitConfig.ConditionUser;
      runnerUnits = lib.filterAttrs (name: _: lib.hasPrefix "github-runner" name || name == "runners.slice")
        system.systemd.user.units;
    in
    decided "nixos-docker-isolation" (
      lib.optional (lib.sort lib.lessThan condition != lib.sort lib.lessThan [ "|${ci}" "|${owner}" ])
        "stub-nixos runs rootless Docker for ${builtins.toJSON condition}, not for the CI user ${ci} and the owner ${owner} each"
      ++ lib.optional system.virtualisation.docker.enable "stub-nixos runs root Docker"
      ++ lib.optional (system.users.groups ? docker) "stub-nixos has a docker group"
      ++ lib.optional (lib.length (lib.attrNames runnerUnits) < 2) "stub-nixos lacks a runner service or slice to check"
      ++ lib.mapAttrsToList (name: _: "stub-nixos runs ${name} for someone other than ${ci}")
        (lib.filterAttrs (_: unit: lib.filter (lib.hasPrefix "ConditionUser=") (lib.splitString "\n" unit.text) != [ "ConditionUser=${ci}" ]) runnerUnits)
      ++ lib.mapAttrsToList (name: _: "stub-nixos has a system unit ${name}, but runners belong in the CI user's manager")
        (lib.filterAttrs (name: _: lib.hasPrefix "github-runner" name) system.systemd.services));

  nixos-android-emulator =
    let
      config = stub.stub-nixos.nixosConfiguration.config;
      owner = stub.stub-nixos.user.name;
      holders = lib.attrNames (lib.filterAttrs (_: user: lib.any (package: lib.getName package == "android-emulator-run") user.packages) config.users.users);
    in
    decided "nixos-android-emulator" (
      lib.optional (holders != [ owner ]) "stub-nixos gives android-emulator-run to ${builtins.toJSON holders}, not to the owner ${owner} alone"
      ++ lib.optional (lib.any (package: lib.getName package == "android-emulator-run") config.environment.systemPackages)
        "stub-nixos gives android-emulator-run to every user"
      ++ lib.optional (config.users.groups.kvm.members != [ ]) "stub-nixos puts ${toString config.users.groups.kvm.members} in the kvm group");

  root-reloads = decided "root-reloads" (lib.concatLists (lib.mapAttrsToList
    (name: m: lib.concatLists (lib.mapAttrsToList
      (id: step: map (path: "${name}: ${id} declares ${path} with no reload, and its reader reads it only when told")
        (lib.filter
          (path: step.files.${path}.reload == "" && lib.any (dir: lib.hasPrefix dir path)
            [ "/etc/systemd/system/" "/etc/systemd/resolved.conf.d/" "/etc/udev/rules.d/" "/etc/NetworkManager/conf.d/" ])
          (lib.attrNames step.files)))
      m.configuration.config.dotfiles.root))
    (lib.filterAttrs (_: m: m.platform == "linux") stub)));

  session-secrets =
    let
      homeOf = m: if m.platform == "darwin" then m.configuration.config.home-manager.users.${m.user.name} else m.configuration.config;
      problems = name: m:
        let
          h = homeOf m;
          writer = h.dotfiles.services.dotfiles-session-env or null;
          gui = m.platform == "linux" && !m.traits.headless;
          units = lib.optionalAttrs (m.platform == "linux") h.systemd.user.services;
          setsValues = lib.filterAttrs (_: u: lib.hasInfix "set-environment" (builtins.toJSON (u.Service or { }))) units;
        in
        lib.optional (writer == null) "${name}: no session env writer"
        ++ lib.optional (writer != null && lib.last writer.command != (if gui then "import" else "file-only"))
          "${name}: the session env writer ${if gui then "does not import" else "imports"} keys into the systemd user session"
        ++ map (u: "${name}: ${u} sets the user session environment, and values would be on its command line") (lib.attrNames setsValues)
        ++ map (u: "${name}: ${u} still writes a session env file of its own") (lib.filter (u: units ? ${u}) [ "infisical-env-sync" "bitwarden-env-sync" "api-keys" ]);
    in
    decided "session-secrets" (lib.concatLists (lib.mapAttrsToList problems stub));

  power-and-tailnet = decided "power-and-tailnet" (import ./power-and-tailnet.nix { inherit dot lib; });

  enablement = decided "enablement" (import ./enablement.nix { inherit dot lib; });

  provider-tooling = decided "provider-tooling" (import ./provider-tooling.nix { inherit dot lib; });

  integrations = decided "integrations" (import ./integrations.nix { inherit dot lib; });

  dev-extras = decided "dev-extras" (import ./dev-extras.nix { inherit dot lib; });

  mac-server = decided "mac-server" (import ./mac-server.nix { inherit dot lib; });

  t3code = decided "t3code" (import ./t3code.nix { inherit dot lib; });

  orca-server = decided "orca-server" (import ./orca-server.nix { inherit dot lib; });

  github-ssh = import ./github-ssh.nix { inherit dot lib pkgs; };

  tailscale-by-hand = import ./tailscale-by-hand.nix { inherit lib pkgs stub; };

  github-runners = import ./github-runners.nix { inherit lib pkgs stub; };

  auto-apply = import ./auto-apply.nix { inherit inputs lib pkgs; };

  auto-apply-outcomes = import ./auto-apply-outcomes.nix { inherit pkgs; };

  auto-apply-key = import ./auto-apply-key.nix { inherit pkgs; };

  infisical-consumers = import ./infisical-consumers.nix { inherit lib pkgs stub; };

  infisical-projects = import ./infisical-projects.nix { inherit dot lib pkgs stub; };

  credential-chain = import ./credential-chain.nix { inherit dot lib pkgs stub evalHome; };

  credential-delivery = import ./credential-delivery.nix { inherit lib pkgs stub evalHome; };

  agent-shells = import ./agent-shells.nix { inherit dot lib pkgs stub; };

  user-session = import ./user-session.nix { inherit dot lib pkgs stub; };

  secrets-audit = import ./secrets-audit.nix { inherit lib pkgs stub evalHome; };

  bitwarden-consumers = import ./bitwarden-consumers.nix { inherit dot lib pkgs stub; };

  no-secrets = import ./no-secrets.nix { inherit lib pkgs; machines = real; };

  no-secrets-bitwarden = import ./no-secrets.nix { inherit lib pkgs; machines = { inherit (stub) stub-bitwarden-server; }; };

  mutable = import ./mutable.nix { inherit pkgs evalHome; };

  root-apply = import ./root-apply.nix { inherit lib pkgs evalHome; };

  build-trust = import ./build-trust.nix { inherit lib pkgs stub evalHome; };

  nixos-build-trust = decided "nixos-build-trust" (import ./nixos-build-trust.nix { inherit dot lib; });

  nixos-forward-only-users = import ./nixos-forward-only-users.nix { inherit lib pkgs stub; };

  darwin-forward-only-users = import ./darwin-forward-only-users.nix { inherit lib pkgs stub; };

  disk-health = import ./disk-health.nix { inherit lib pkgs stub; };

  nixos-secrets-server-web = import ./nixos-secrets-server.nix { inherit inputs pkgs; part = "web"; };

  nixos-secrets-server-shell = import ./nixos-secrets-server.nix { inherit inputs pkgs; part = "shell"; };

  nixos-secrets-server-phone = import ./nixos-secrets-server.nix { inherit inputs pkgs; part = "phone"; };

  nixos-secrets-server-settings = decided "nixos-secrets-server-settings" (import ./nixos-secrets-server-settings.nix { inherit dot lib; });

  nixos-secrets-server-disk = import ./nixos-secrets-server-disk.nix { inherit inputs pkgs; };

  nixos-tailscale = decided "nixos-tailscale" (import ./nixos-tailscale.nix { inherit dot lib; });

  home-guards = decided "home-guards" (import ./home-guards.nix { inherit dot evalHome; });

  services = decided "services" (import ./services.nix { inherit inputs lib; });

  dot-switch = import ./dot-switch.nix { inherit pkgs; };

  flake-checks-tool = import ./flake-checks-tool.nix { inherit pkgs; };

  private-closure = import ./private-closure.nix { inherit dot pkgs; };

  dot-shellcheck = pkgs.runCommand "check-dot-shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
    shellcheck ${../dot} ${../bootstrap} ${../tools/leak-scan}
    touch $out
  '';

  no-comments = pkgs.runCommand "check-no-comments" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    cd ${../.}
    python3 -I ${../tools/no-comments} .
    touch $out
  '';

  script-interpreters = pkgs.runCommand "check-script-interpreters" { } ''
    cd ${../.}
    wrong=$(find . -type f -exec awk 'FNR == 1 && /^#!/ && !/^#! *(\/bin\/sh|\/usr\/bin\/env)( |$)/ { print FILENAME ": " $0 } { nextfile }' {} +)
    if [ -n "$wrong" ]; then
      echo "These scripts name an interpreter that NixOS does not have. Use /usr/bin/env or /bin/sh:"
      echo "$wrong"
      exit 1
    fi
    touch $out
  '';

  leak-scan = import ./leak-scan.nix { inherit lib pkgs; inherit (inputs) private; };
}
