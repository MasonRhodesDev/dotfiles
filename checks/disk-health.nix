{ lib, pkgs, stub }:
let
  config = stub.stub-nixos.nixosConfiguration.config;
  service = config.systemd.services.disk-health.serviceConfig;
  answer = pkgs.writeText "answer.json" (builtins.toJSON {
    serial_number = "never-copy-this";
    smart_status.passed = true;
    ata_smart_attributes.table = [
      { id = 5; raw.value = 0; }
      { id = 187; raw.value = 2; }
      { id = 197; raw.value = 12345; }
    ];
  });
in
assert lib.hasSuffix "/bin/disk-health /dev/sda" service.ExecStart;
pkgs.runCommand "check-disk-health" { nativeBuildInputs = [ pkgs.jq pkgs.shellcheck ]; } ''
  shellcheck -s bash ${../modules/nixos/disk-health/disk-health}
  mkdir bin state
  printf '#!%s\ncat "$ANSWER"\nexit 32\n' ${pkgs.runtimeShell} > bin/smartctl
  chmod +x bin/smartctl
  export PATH=$PWD/bin:$PATH STATE_DIRECTORY=$PWD/state ANSWER=${answer}
  run() { ${pkgs.runtimeShell} -euo pipefail ${../modules/nixos/disk-health/disk-health} /dev/sda; }

  run
  [ "$(jq -c 'del(.time)' state/sda.json)" = '{"passed":true,"pending":12345,"uncorrectable":0,"reallocated":0,"reported":2}' ]
  [ "$(stat -c %a state/sda.json)" = 644 ]
  cp state/sda.json before
  echo '{}' > nothing
  ! ANSWER=$PWD/nothing run
  cmp before state/sda.json
  [ "$(ls state)" = sda.json ]
  touch $out
''
