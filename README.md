# dotfiles

One Nix flake configures a set of machines, with home-manager on Linux distros (not NixOS) and nix-darwin on macOS. Every piece of configuration is a solution that says which machines it is for. The machines themselves live in a separate private repository, so this one holds no personal data.

## Layout

| Path | What it holds |
|------|---------------|
| `traits.nix` | The traits a machine states, each with a fixed set of values: `headless`, `form`, `profile`, `secrets`, `uses`, `hardware`. |
| `solutions/` | The solutions, in groups. A group is a directory with a `_group.nix`, and the top level holds groups only. |
| `lib/` | Resolves a machine's traits to the solutions it gets, and composes them into one home-manager or nix-darwin configuration. |
| `modules/` | Shared modules the solutions build on, for files an app also writes, root steps, credentials, services and reports. `modules/nixos/` is the base of a NixOS system configuration. |
| `checks/` | The flake checks. `nix flake check` runs them. |
| `private-stub/` | An example private repository. It is the default of the `private` input. |
| `dot` | The command that builds and switches a machine. |
| `bootstrap` | Sets up a fresh machine and runs its first switch. |

## Solutions

A solution is a `.nix` file, or a directory with a `default.nix`, whose name is its id. It sets `name`, `description` and `platforms` (`linux`, `darwin` or both), and puts its configuration in one or more slots:

| Slot | Is |
|------|----|
| `home` | a home-manager module for every platform |
| `linux.home`, `darwin.home` | a home-manager module for one platform |
| `linux.root` | a step that needs root on a Linux distro, such as files under `/etc`, system units or distro packages |
| `darwin.system` | a nix-darwin module |

`when` limits a solution, or a whole group, to machines whose traits match, as in `when = { headless = false; uses = "gaming"; }`. `requires` and `conflicts` name other solutions, and `checks` adds flake checks. A switch runs the root steps with sudo, and only when they changed since the last run.

## Declaring a machine

The private repository has this shape:

```
identity.nix
machines/
  <machine>.nix
```

`identity.nix` holds what every machine shares: the name and email addresses for git, the git `includeIf` rules, and `leakTerms`, the names and hosts the leak scan must never find in this repository. `private-stub/identity.nix` is an example.

A machine entry is named for the machine's short hostname (its LocalHostName on macOS):

```nix
{
  system = "x86_64-linux";
  traits = { headless = false; form = "laptop"; profile = "personal"; secrets = "none"; uses = [ "dev" ]; };
  user = { name = "alex"; home = "/home/alex"; };
  private = { };
}
```

`system` is `x86_64-linux`, `aarch64-linux` or `aarch64-darwin`. `private` holds values that belong to this machine alone, such as monitor names, which some solutions read. `exclude` drops solutions or whole groups by id, and `include` names solutions the machine must get, so evaluation fails when its traits rule one out. The machines in `private-stub/machines/` use every trait value between them, and a check keeps it so.

A Linux machine entry can also opt into a NixOS system configuration:

```nix
{
  system = "x86_64-linux";
  traits = { ... };
  user = { name = "alex"; home = "/home/alex"; };
  nixos.modules = [ ../nixos/<host>-hardware.nix ../nixos/<host>-config.nix ];
}
```

With `nixos.modules` set, the flake exposes `nixosConfigurations.<name>` built from the generic modules in `modules/nixos/` plus the host-specific modules the entry names. The host modules set `dotfiles.nixos` options (`stateVersion`, `timeZone`, `ownerAuthorizedKeys`, `tailscale.enable`, `ciUser`, `forwardOnlyUsers`, and so on) and the hardware configuration. The home-manager output stays available on the same machine, so the owner's user environment is managed by `dot switch` as before and is fully isolated from the system switch.

To start your own, copy `private-stub` into a new repository named like this one with `-private` on the end, next to it on the same host, and edit it.

## Setting up a machine

```sh
git clone <your fork> ~/.local/share/dotfiles-flake
sh ~/.local/share/dotfiles-flake/bootstrap
```

The bootstrap installs Nix if it is missing, signs in to GitHub with an SSH key so the private repository can be fetched, and runs `dot switch`. Run from elsewhere, `sh bootstrap <repo url>` clones the repository to `$DOTFILES_DIR` (default `~/.local/share/dotfiles-flake`) first.

## Infisical projects and Nomad

`private.infisical` names the one Infisical project whose keys the session env carries. On a machine with `secrets = "infisical"`, more keys in the entry read from other projects. They work on Linux and macOS, are installed by home-manager for that user only, and do nothing when the entry leaves them out.

```nix
private.infisicalProjects.<alias> = {
  projectId = "<project id>";
  environment = "<environment slug>";
};
private.infisicalCredentials."github/packages-token" = "<alias>";
private.nomad = {
  address = "http://nomad.example.com:4646";
  token = { project = "<alias>"; path = "/<folder>"; key = "<secret name>"; };
};
```

| Option | Is |
|--------|----|
| `private.infisicalProjects.<alias>.projectId`, `.environment` | the project and the environment slug |
| `private.infisicalProjects.<alias>.path` | the folder to read when the command names none. Optional, `/` by default. |
| `private.infisicalCredentials."<credential>"` | the alias of the project that holds a credential the flake declares, for a secret several machines share. The folder and name stay the same: `github/packages-token` is `PACKAGES_TOKEN` in `/github`. Optional, the project in `private.infisical` by default. |
| `private.nomad.address` | the Nomad API address, used when `NOMAD_ADDR` is unset or empty |
| `private.nomad.token.project`, `.key` | the alias and the secret that holds the Nomad token |
| `private.nomad.token.path` | the folder that holds the secret. Optional, the alias's path by default. |
| `private.nomad.package` | the nixpkgs attribute of the CLI. Optional, `nomad_2_0` by default. |

`infisical-project <alias> <args>` logs in with the machine identity in `~/.config/infisical/machine.env` and runs `infisical <args>` against that project and environment. The identity needs access to each project. For example:

```sh
( KEY=$(infisical-project <alias> secrets get KEY --plain --silent) && [ -n "$KEY" ] && export KEY && <command> )
infisical-project <alias> run -- <command>
```

The first form gives one command one secret, and is the one for agents. The test for an empty value is there because the CLI can exit 0 for a name that does not exist. The second form gives the command every secret in the folder, so keep it for programs that need them all.

The command under `run` gets those secrets, without `INFISICAL_TOKEN` or the machine identity's client id and secret. `run` comes right after the alias, or after `secrets-manager`. Between `run` and `--` go only long options, with each value after `=`, as in `run --path=/<folder> --watch -- <command>`. The command comes after `--`, and its name cannot start with `-` or contain `=`. Every other form except `run --help` is refused before the login, `run --command` included, so use `run -- sh -c '<commands>'` for a shell line. `agent-proxy` is refused too, because the commands it starts would inherit the token.

`nomad` reads the token through `infisical-project` on each run and passes it to the real CLI in its environment, never in an argument or a file. If `NOMAD_TOKEN` is set, the wrapper uses it and does not ask Infisical, so `NOMAD_TOKEN= nomad fmt` runs offline without a token. A non-empty `NOMAD_ADDR` also wins, and the token then goes to that address. An empty `NOMAD_ADDR` counts as unset.

nixpkgs marks Nomad unfree and the public cache does not hold it, so the first switch compiles it.

## A server for secrets

`dotfiles.nixos.secretsServer` turns a NixOS machine into an Infisical server that does nothing else. `private-stub/machines/stub-secrets-server.nix` is an example.

Infisical runs from its official image, pinned by digest, and talks to its database over local sockets. It can open no connection of its own. A web server in front decides by address what gets through: `admins` reach everything, `writers` log in as a machine and read and change secrets, and `readers` only read them. It logs who asked for which project and path, never a value. The machine makes its own certificate. Clients trust `/var/lib/secrets-server-tls/authority.crt`, which is valid for that one name.

The shell takes only SSH keys on a hardware key, with a touch and the PIN for each connection. It has no root, no forwarding and no second session, and it ends when idle or at a time limit. Root over SSH runs one action for each connection:

| Action | Does | From |
|--------|------|------|
| `status`, `restart`, `backup`, `reboot` | what the name says | `admins` and `shell.addresses` |
| `logs reads`, `logs logins`, `logs commands` | shows the last 200 lines | `admins` and `shell.addresses` |
| `update <commit>` | makes a backup, builds that commit of `update.flake`, switches to it, and goes back if Infisical does not answer or a service it needs has failed. Other failed units, such as a login session that hit its limit, do not undo it. The audit system is locked until a restart, so its changes wait for `reboot` | `admins` |
| `rollback` | switches to the system before this one | `admins` |

Put a device where agents run in `shell.addresses`, not in `admins`. An agent there can type into a shell you have open, can read your PIN as you type it, and can use a touch you meant for something else. It then gets what that shell or that one action can do, but it cannot change what runs on the server.

Without a hardware key, set `shell.secondFactor` to `password`. The SSH key then lives in the phone, and each connection also asks for the login password. Only `admins` may connect that way, and they also get the keyboard actions below.

`outbound.deny` names networks the server never opens a connection to, such as the one it is plugged into. `outbound.allow` keeps the name server and the backup target reachable.

In a virtual machine, whoever has root on the host can read the memory, the disk and the state of the virtual TPM. None of the limits here hold against that.

With hardware keys, a free root shell exists only at the keyboard, with the password and a hardware key from `consoleKeys`. `secrets-server` has more actions there: `restore`, `import-key`, `show-key`, `show-setup-token`, `lock-disk` and `disk-hash`. Root can change the logs on the machine, so each backup carries a copy of the last day.

With `disk.device`, the TPM opens the encrypted disk at the start, after Secure Boot has checked the boot files. To set it up:

1. Format the partition with a password that you keep on paper, install, and put the firmware in the Secure Boot setup mode. The first install makes the keys and enrolls them.
2. Turn Secure Boot on, set a firmware password, start the machine with the paper password and run `secrets-server lock-disk <partition>`. It refuses while Secure Boot is off.
3. Restart, run `secrets-server disk-hash` and put the result in `disk.volumeKeyHash`. The start then refuses another disk in this one's place.

A backup is locked with the age keys in `backup.recipients`, and `backup.target` receives it over SSH. Keep the private age key and the output of `show-key` on paper, because a restore on another machine needs both.

## A copy of the game ROMs

On a Linux machine with `uses = [ "gaming" ]`, `private.romCopy` copies a folder of ROMs to a server several times a day. Once a week it compares both by checksum. Without the option, nothing is installed.

```nix
private.romCopy = {
  source = "/srv/roms";
  server = "roms@nas.example.com";
};
```

| Option | Is |
|--------|----|
| `private.romCopy.source` | the folder to copy. It is only read. |
| `private.romCopy.server` | the SSH login on the server, whose host key must be in `known_hosts` |
| `private.romCopy.key` | the private SSH key. Optional, `~/.ssh/rom-copy` by default. |
| `private.romCopy.calendar`, `.verifyCalendar` | the systemd calendar of the copy and of the check. Optional, every 4 hours and Saturday at 14:00 by default. |

The server decides what the key may do, so give the key a forced command there. That command reads `SSH_ORIGINAL_COMMAND` and answers these requests:

| Request | The server |
|---------|------------|
| `ready` | exits 0 when it takes a copy now, 75 when it is busy, which puts the copy off without an error |
| `rsync --server ... . current/` | receives the files. The client deletes what is gone from the source, so add `--backup` and `--backup-dir` here to keep deleted and changed files. |
| `report copy ok`, `report copy failed`, `report verify ok`, `report verify failed` | records the result. Raise the alert on the server, by the age of the last good copy, so that it also notices a copy that never ran. |

## A tunnel user on a Mac

On a Mac, `private.forwardOnlyUsers.<name>` lets another machine log in over SSH to reach a few local ports and nothing else: no shell, no command, no other port and no Unix socket. Remote Login must be on. Without the option, nothing is created.

```nix
private.forwardOnlyUsers.tunnel = {
  uid = 550;
  authorizedKeys = [ "ssh-ed25519 <public key>" ];
  from = [ "192.0.2.10" ];
  permitOpen = [ "127.0.0.1:8080" ];
};
```

| Key | Is |
|-----|----|
| `private.forwardOnlyUsers.<name>.uid` | a free user ID from 502 up. nix-darwin never deletes an account below that. |
| `private.forwardOnlyUsers.<name>.authorizedKeys` | public keys without options in front |
| `private.forwardOnlyUsers.<name>.from` | the addresses or networks the keys work from |
| `private.forwardOnlyUsers.<name>.permitOpen` | the `host:port` pairs that connections may go to, each with one port |
| `private.removedForwardOnlyUsers` | names of accounts that the next switch deletes |

The account takes no password: the switch removes its credential right after it creates it, tries an empty password, and deletes the account again when that could work. It is hidden, is in the group `staff`, and has `/var/empty` as home and `/usr/bin/false` as shell. A switch stops before it changes anything when the name or the number belongs to another account, or when an account to delete has a login shell.

macOS lets a switch create or delete the account only from a graphical session, or over SSH when Remote Login allows full disk access for remote users. To remove the account, drop the entry and keep its name in `private.removedForwardOnlyUsers` for one switch.

## A copy of another machine

On Linux, `private.machineCopy.<name>` copies the parts of another machine that exist nowhere else to this one each night. Without the option, nothing is installed.

```nix
private.machineCopy.devbox = {
  server = "devbox.example.com";
  folder = "/srv/copies/devbox";
  alarmUrl = "http://alertmanager.example.com:9093/api/v2/alerts";
  databases = [ ".config/app/state.sqlite" ];
  parts = [ { path = ".config/app"; exclude = [ "/logs/" ]; } { path = "/var/lib/disk-health"; } ];
  repos = [ "repos" ];
  health = { path = "/var/lib/disk-health/sda.json"; known.pending = 8; };
};
```

Paths on the other machine are relative to the home of the SSH login, or absolute. A path with `..` is refused.

| Option | Is |
|--------|----|
| `server` | the SSH host, whose host key must be in `known_hosts`. It needs `git`, `python3`, `rsync` and `ionice`. |
| `folder` | where the copies go. Each good run makes a new dated folder, and `latest` points at the newest. |
| `alarmUrl` | the Alertmanager address that gets the alerts |
| `databases` | SQLite files. Each is copied whole while it is in use, and left out of `parts`. |
| `parts` | folders to copy, each with a `path` and an optional list of rsync `exclude` patterns |
| `each`, `repos` | folders whose subfolders are copied one by one, without what a build can make again. In `repos`, commits that are on no remote also go into a git bundle under `unpushed`. |
| `exclude`, `rebuilt` | the rsync patterns that are always left out, and those left out of `each` and `repos`. Optional. The defaults leave out common sign-in and key files, and folders such as `node_modules`. |
| `calendar`, `rate` | the systemd calendar, 03:30 by default, and the rsync limit for the bandwidth, `8M` by default |
| `maxAgeHours` | how old the last good copy may be, 30 by default |
| `warnFreeGb`, `minFreeGb` | the free space that raises an alert, 80 by default, and the one that stops the copy, 60 by default |
| `health.path` | the file that `dotfiles.nixos.diskHealth` writes on the other machine. One of `parts` must hold it. Optional. |
| `health.known` | the counts that raise no alert: `pending`, `uncorrectable`, `reallocated`, `reported`. Each is 0 by default. |
| `health.maxAgeHours` | how old that file may be, 48 by default |

The program stores unchanged files once, as hard links, and never deletes a copy. So do not edit a file inside a copy, because the change would show in every copy that shares it. After each run it opens the databases, tests the git repositories and restores the bundles. Every 15 minutes it looks at the result and sends these alerts:

| Alert | Means |
|-------|-------|
| `MachineCopyFailed` | the last run or its test failed |
| `MachineCopyUnreadable` | files could not be read. The list is in `logs`. |
| `MachineCopyOld` | there is no good copy from the last `maxAgeHours` |
| `MachineCopySpace` | little space is free for the copies |
| `MachineDiskWorse` | a count of the other machine's disk is above `health.known`, or the disk no longer calls itself healthy |
| `MachineDiskUnwatched` | the counts are missing or old |

This machine sends the alerts, so none arrives while it is off. A run that takes longer than six hours is stopped and counts as failed. A failed run starts again after 30 minutes, up to three times in all. The next one goes on from where it stopped.

## The screen of a desktop from another machine

On an Arch desktop, `private.remoteScreen` runs the VNC server [ReFrame](https://reframe.alynx.one/), which shows the login screen and the lock screen too. Without the option, nothing is installed.

```nix
private.remoteScreen = {
  address = "192.0.2.10";
  clients = [ "192.0.2.20" ];
  monitor = { connector = "DP-1"; x = 1920; y = 0; width = 2560; height = 1440; };
  desktop = { width = 4480; height = 1440; };
};
```

| Option | Is |
|--------|----|
| `private.remoteScreen.address` | the address of this machine that the port opens on |
| `private.remoteScreen.clients` | the addresses that may connect. Every other one is dropped. |
| `private.remoteScreen.interface` | the network interface of the port. Optional, `tailscale0` by default. |
| `private.remoteScreen.port` | the port. Optional, 5900 by default. |
| `private.remoteScreen.monitor` | the monitor to show: its connector from `/sys/class/drm`, its size, and its position in the whole desktop, 0 by default |
| `private.remoteScreen.desktop` | the size of all monitors together. Optional, the size of `monitor` by default. |
| `private.remoteScreen.layout` | the keyboard layout. Optional, `us` by default. |
| `private.remoteScreen.appleKeys` | `true` when the clients use Apple's Screen Sharing, which sends Cmd as Alt and Option as Meta. Cmd then acts as Super and Option as Alt. Optional, `false` by default. |

`reframe` is in the AUR and in no repository of the distro, so install it before the switch. The first switch makes a random password and later ones keep it. To read it, run `sudo grep '^password=' /etc/reframe/remote-screen.conf`. To get a new one, delete that file and run `sudo systemctl restart reframe-server@remote-screen.service`. The server writes its config again each time it starts, and it does not start when that fails. VNC does not encrypt the picture or the keys, so use an interface that does, such as a tailnet.

## Agents without the session secrets

By default every bash loads the session env, and so do the agents that start from one. `private.agentsNameSecrets = true` in a machine's entry keeps it from them:

- A shell that carries an agent's variable, such as `CLAUDECODE`, loads no session key. It also drops the keys it inherited, but only while `BASH_ENV` points at the session env. Without that it keeps them, because it cannot tell them from a secret that was named for one command. So in a shell that still has `BASH_ENV`, `KEY=x bash -c ...` loses `KEY` if it is a synced name.
- `claude` typed in a terminal starts without the keys where the `dev-slice` solution is installed, which is on Linux only. Claude started another way, such as by its path, from a script or through `claude-bedrock`, and Claude on macOS keep them in their own process, and only their shells drop them.
- A shell that reads the login files without a terminal, such as `bash -lc` in a script or the shell behind `ssh <host> '<command>'`, loads nothing.
- On a Linux desktop the systemd user session no longer gets the keys, so a new user service has none of them. The switch removes the keys that the sync put there and leaves every other variable alone. While the option is on, setting one of these names in the systemd user session by hand does not last: the sync removes every name that `~/.config/dotfiles/env.sh` holds or has held since the sync last started. A service that is already running, and every agent it starts, keeps its keys until you restart the service. A service that needs a secret must fetch it by name.
- An agent that sets none of the known variables counts as you. The older `@mariozechner/pi-coding-agent`, which sets only `PI_CODING_AGENT`, is one.
- Your own terminals load the session env as before, unless they inherit an agent's variable. A window in a tmux server that an agent started does inherit it, so it has no session keys.

To get the keys back in such a terminal, start a shell without the agents' variables:

```sh
env -u ORCA_SHELL_PATH_PROBE -u ORCA_AGENT_SESSION_ID -u CLAUDECODE -u AI_AGENT -u CODEX_THREAD_ID -u OPENCODE bash -l
```

New windows of that tmux server still inherit the variable until you restart the server from a terminal of your own.

An agent then fetches the one secret that a command needs:

```sh
( KEY=$(infisical-project <alias> secrets get KEY --plain --silent) && [ -n "$KEY" ] && export KEY && <command> )
```

A machine without `infisical-project` has other ways to do the same. The `infisical-secrets` skill in `solutions/secrets/runtime/infisical-sync/SKILL.md` lists them in order.

The option writes `~/.config/dotfiles/agents-name-secrets`. To undo it, delete that file. The systemd user session gets the keys back within about 10 seconds, and agents and services get them when you restart them. The next switch writes the file again while the option is set.

This prevents accidents and is not a barrier. An agent runs as you, so it can still read any secret on purpose.

## Orca as a service

On a Linux machine that hosts agents, `private.orcaServer` in its entry runs Orca as a systemd user service. The service starts at boot and restarts after a crash, and the Orca app is only a window connected to it.

```nix
private.orcaServer = {
  bind = "0.0.0.0";
  alarmUrl = "http://alertmanager.example.com:9093/api/v2/alerts";
};
```

| Option | Is |
|--------|----|
| `bind` | the address the server listens on. Optional, `127.0.0.1` by default. |
| `port` | its port. Optional, `6768` by default, which is the port of the Orca app. |
| `alarmUrl` | the Alertmanager address that gets an alert when Orca does not answer three checks in a row, five minutes apart. Optional. |

The switch installs the service but does not start it, because the Orca app still owns the profile. Open the app once, so that Orca unpacks its command line tool, and then run:

```sh
systemd-run --user --collect --unit orca-server-takeover ~/.local/bin/orca-server takeover
```

It quits the app, copies the profile to `~/.local/state/orca-server/profile-before-takeover`, starts the service and opens a window connected to it. If the service does not answer within a minute, the app gets its profile back. `orca-server back` undoes a takeover later: it closes the window, stops the service and opens the app. The copy stays, and you move it away before the next takeover.

The window has a profile of its own in `~/.config/orca-window`, and at first it shows only this machine's bots. To see the bots of another Orca server that the service knows, the window needs its own pairing with that server. `orca-server join` lists the servers that the window does not have yet, with the address to use for each. Orca issues a pairing only on the server itself, so run the command there and pipe its output into the window:

```sh
ssh <server> orca pair --address <address> --json | orca-server join "<server name>"
```

A server that the service reaches through SSH gets the local address of that tunnel, so it opens no port.

The service runs Orca's Electron server, because its Node server serves no profile with saved SSH hosts and cannot read what the app sealed in the login keyring. After a boot the keyring stays locked until you log in. The server then starts without the sign-ins saved there, and restarts once when a graphical login opens the keyring within two minutes. A dotfiles switch never restarts the service, so a changed unit waits for its next start. After an update of the app, `systemctl --user restart orca-server` starts the new version. `systemctl --user stop orca-server` stops Orca without an alert.

## NixOS

A NixOS machine declares its system through `nixos.modules` in the entry. The flake emits `nixosConfigurations.<name>`, which `nixos-rebuild` builds and switches:

```sh
sudo nixos-rebuild switch --flake <flake>#<name>
```

On a machine where the owner is not in `wheel`, the switch runs as root over SSH from another trusted machine:

```sh
ssh root@<host> "nixos-rebuild switch --flake <flake>#<name>"
```

or, from the owner's desktop:

```sh
nixos-rebuild switch --flake <flake>#<name> --target-host root@<host>
```

The home-manager side of the same machine stays on `dot switch`, run as the owner. On NixOS, dot runs no root steps, so a NixOS desktop or laptop must set the roaming firewall, the tailnet roaming hook and the screen lock's PAM file (`/etc/pam.d/hyprlock`) in its own host modules before it is used. A NixOS machine must also set `dotfiles.nixos.tailscale.ownerIsOperator = true` for its owner to be the tailscale operator. Owner and CI users are separate accounts with their own groups and 700 homes. Rootless Docker is per user: `ciUser.rootlessDocker` (on by default) and `owner.rootlessDocker` (off by default) each start a daemon with its own socket and data. There is no docker group and no root Docker, so neither user can reach the other's containers.

### Builds from another machine

`trustedBuildHosts` lets the machine accept store paths that another of your machines built and signed, so it can copy them instead of compiling:

```nix
dotfiles.nixos.trustedBuildHosts = [ "<name in identity.buildHosts>" ];
```

It is empty by default. The signing key of a listed host is as powerful as root on this machine.

### Android emulator

`owner.androidEmulator.enable` gives the owner `android-emulator-run` and a JDK. The command boots a new headless emulator, runs a command against it, and deletes it when the command ends:

```sh
android-emulator-run flutter drive --driver=test_driver/app_test.dart --target=test_driver/app.dart
android-emulator-run bash
```

`ANDROID_SERIAL` names the emulator, and `adb` is on the `PATH` if you have none of your own. The emulator runs Android 16 (API 36) with Google APIs on x86_64. The command starts when the emulator has booted and finished its first-boot work, because an app started earlier can stop responding. `android-emulator-run --help` lists the settings for the hardware profile, memory, cores and waiting times.

Each run has its own virtual device and its own network. The emulator, `adb` and your command reach the internet, but not the machine's `localhost`, and no other user or run can reach them. An `adb` server on the shared `localhost` would let any user on the machine connect to the owner's sockets through `adb reverse`.

The option adds nobody to the `kvm` group, because the udev rules of systemd let every user open `/dev/kvm`. It installs no Flutter and no SDK for builds. Projects pin those themselves, and `enableNixLd` lets their downloaded tools run. Setting the option accepts the Android SDK licenses, and the first build downloads the emulator and its system image from Google.

### The health of a disk

`dotfiles.nixos.diskHealth.devices = [ "/dev/sda" ];` reads the error counts of ATA disks once a day and after each boot. It writes them to `/var/lib/disk-health/<name>.json`, which every user can read. The file holds no serial number, and no self-test starts. `private.machineCopy` on another machine can copy the file and send an alert when a count rises.

### GitHub Actions runners

`ciUser.githubRunners.runners` runs GitHub Actions runners as the CI user in the CI user's rootless Docker. Each entry is one registration target, an organization or a repository:

```nix
dotfiles.nixos.ciUser.githubRunners.runners.<runner> = {
  url = "https://github.com/<org>";
  labels = [ "<label>" ];
};
```

The image is built locally from `modules/nixos/github-runners/gha-runner.Dockerfile`, or the `dockerfile` option. All runners and the image build share one cap set by `memoryMiB` and `cpus` (6 GiB with no swap, and 4 CPUs, by default), and each container gets the same cap, lowered to the machine's CPU count if that is smaller, so one large job can use all of it. The build uses Docker's legacy builder, because BuildKit in rootless Docker 29.9.3 ignored `--cgroup-parent` when tested and would run the build outside the cap.

No GitHub token is stored on the machine. A runner registers once, from a one-time registration token that root writes to a tmpfs directory only the CI user can read. The unit reads the token, deletes its file, and passes the token on stdin to a registration container, which hands it to `config.sh` in its environment. Only GitHub's runner credentials are kept, in the CI user's `~/.local/state/github-runners/<runner>`. From a machine signed in to `gh` as an admin of the target:

```sh
gh api -X POST orgs/<org>/actions/runners/registration-token --jq .token \
  | ssh root@<host> 'install -o <ci user> -g <ci user> -m 600 /dev/stdin /run/github-runner-registration/<runner> \
      && systemctl --user -M <ci user>@ restart github-runner-<runner>'
```

For a repository target, use `repos/<owner>/<repo>/actions/runners/registration-token`. The token is valid for an hour. The restart registers the runner, and the unit starts with the CI user's lingering manager at boot. A token that fails is still deleted, so fetch a fresh one and run the command again. The same command registers a runner again, for example after it was removed on GitHub.

A switch leaves the runners running. When it changed them, their Dockerfile or the Docker daemon, it starts `github-runners-rollout` in the CI user's manager, which works in this order:

1. It builds the new image. If the build fails, no runner is touched.
2. It takes one runner at a time, waits until Docker confirms that no job runs in its container, restarts it, and waits until it listens for jobs. If a runner does not get there within `registerTimeoutSec` (300 by default), the rollout stops, the remaining runners keep their old configuration, and the rollout tries again later. The same happens when Docker does not answer 30 times in a row.
3. When every running runner is on the new configuration, it removes the images of earlier Dockerfiles.

A changed Docker daemon serves all runners, so the rollout stops each one as it becomes idle, restarts the daemon, and then starts them one at a time. The owner's Docker daemon is not restarted by a switch either. It changes when it next starts.

A lock lets only one unit build the image, so runners that start together build it once. A job that GitHub assigns in the moment between the idle check and the restart is cancelled. Follow a rollout as root with `journalctl _SYSTEMD_USER_UNIT=github-runners-rollout.service`.

Each job runs in a container created from the image for that job alone, with `run.sh --once`, and removed when it exits. The next job gets a new container, so keys, `~/.docker/config.json` and packages installed with `sudo` in one job are gone for the next. Only the registration persists, mounted read only. A job can still read the runner's credentials while it runs, so use a runner only for repositories whose workflows you trust.

If the runner exits without having started a job, the unit fails and systemd starts it again after 30 seconds, backing off to 30 minutes. A completed job resets the backoff. If only some of the registration files are present, the unit fails and stays stopped, naming the missing files, until a new registration token is written and the unit restarted as above.

### Applying merged changes automatically

`autoApply` makes the machine follow both repositories and switch by itself, with nobody confirming:

```nix
dotfiles.nixos.autoApply = {
  enable = true;
  flake = "git+https://github.com/<you>/dotfiles";
  private = "git+ssh://git@github.com/<you>/dotfiles-private";
  deployKey = "/auto-apply/DEPLOY_KEY";
};
```

Whoever can push to `main` in either repository gets root on this machine. It is off by default.

A timer starts the `auto-apply` service, and every `interval` (5 minutes) the service reads the newest revision of `main` in both repositories. For a pair of revisions it has not handled yet, it does the following:

1. It evaluates and builds the system in its own memory limit, `memoryMiB` (6 GiB with no swap), with `maxJobs` and `cores`. The builds run in the service, not in the Nix daemon. A failed build changes nothing and is tried again after an hour.
2. It activates the system without making it the boot default, so a machine that hangs here boots the previous one.
3. It rolls back to the previous system if a unit fails that did not fail before, if the repositories can no longer be reached, if a unit in `requiredUnits` is not active, or if the commands in `healthCheck` fail. A pair that was rolled back is not tried again. The next merge is. The exception is a network outage. If the previous system cannot reach the repositories either, the pair is tried again after an hour, up to `outageRetries` times (3 by default). No switch starts while the repositories are out of reach.
4. It makes the system the boot default. If this fails, it rolls back too. When a run was cut off at this step and the next one cannot finish it, the history says `default-failed`. The service then tries again at each poll and fails until a boot default is set, whatever a newer merge does in the meantime. A newer merge still goes ahead. If the system profile points at another system by then, for example after a switch by hand, that choice is kept.

`/var/lib/auto-apply/history` has one line for each step, with the time, the result, both revisions and the system. The results are `building`, `build-failed`, `postponed`, `switching`, `applied`, `rolled-back`, `rolled-back-outage`, `default-failed`, `default-set` (a later poll finished the boot default) and `default-replaced` (the system profile points at another system by then). `journalctl -u auto-apply` has the same lines and the output. To try a pair again now, delete that file and start `auto-apply`.

`deployKey` names a secret in the Infisical project of `private.infisical`. Make a read-only deploy key for the private repository, and put its private half there in a folder of its own, because the keys in the project's own folder go to every shell that loads the session env. The service logs in with the machine identity in `infisicalIdentity`, by default the owner's `~/.config/infisical/machine.env`, and keeps the key in a tmpfs directory only while it runs. Until the folder and the secret exist, the service does nothing and says so. A refused login or an unreachable Infisical makes it fail. The SSH host key of github.com is pinned, and another host needs an entry in `programs.ssh.knownHosts`.

The owner's home on the same machine still changes only with `dot switch`.

## dot

```sh
./dot [--machine NAME] [--private REF] [--build-host HOST] [COMMAND]
```

| Command | Does |
|---------|------|
| `switch` | Builds the machine and activates it. The default. |
| `plan` | On Linux, lists the files a switch would set aside, the units it would stop and whether it would run the root steps. Changes nothing. |
| `build` | Builds the machine and prints the store path. |
| `show` | Prints the machine's traits, the solutions it gets and what it starts. |
| `why ID` | Prints the traits and `when` conditions that gave the machine solution `ID`. |
| `secrets` | Lists the credentials the machine's solutions expect and whether each one resolves. `--json` for JSON, `--machine NAME` to list another machine's without checking. |
| `behind` | Says whether the last switch here is behind either repository. Changes nothing. |
| `check` | Runs `nix flake check` with the private repository. |

`--machine` defaults to the short hostname. `--private` takes any flake reference, and `--private stub` uses `private-stub`. Without it, dot derives the private repository from the checkout's `origin`, so `git@github.com:you/dotfiles.git` gives `git+ssh://git@github.com/you/dotfiles-private`. `--build-host` evaluates and builds on another machine over SSH and copies only the result back, and `--build-host local` builds here even when the active generation names a build host. `DOTFILES_MACHINE`, `DOTFILES_PRIVATE` and `DOTFILES_BUILD_HOST` set the same three, and `DOTFILES_FLAKE` points dot at another checkout.

`private.updateNotice = true` in a machine's entry shows the output of `behind` in each new interactive shell. It looks at most once an hour, in the background, and never switches.

Without a private repository, try it on the stub machines:

```sh
./dot --private stub --machine stub-headless show
nix flake check
```

## Development

`nix flake check` builds every check against `private-stub`. Among them, `no-comments` fails on any comment in the tree, and `leak-scan` fails on home directories, private addresses, email addresses and the `leakTerms` of the private input. Run it with yours as well:

```sh
nix build .#checks.x86_64-linux.leak-scan --override-input private <your private repo>
```

`nix flake check` evaluates everything in one process. `tools/flake-checks` runs each check in its own, which needs less memory:

```sh
tools/flake-checks plan --base origin/main
tools/flake-checks run machine:stub-headless group:secrets
```

`plan` prints the groups and the machines whose derivations differ from the base. It lists every machine when `flake.lock` or another shared file changed. `run` takes `machine:<name>` and `group:<name>`. The `Flake checks` workflow uses both on each pull request, and runs every machine each night. `Flake checks result` passes only when all of its jobs did.

`git config core.hooksPath .githooks` turns on the pre-commit hook, which runs gitleaks on staged changes.

## License

MIT
