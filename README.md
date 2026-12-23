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

With `nixos.modules` set, the flake exposes `nixosConfigurations.<name>` built from the generic modules in `modules/nixos/` plus the host-specific modules the entry names. The host modules set `dotfiles.nixos` options (`stateVersion`, `timeZone`, `ownerAuthorizedKeys`, `tailscale.enable`, `ciUser`, and so on) and the hardware configuration. The home-manager output stays available on the same machine, so the owner's user environment is managed by `dot switch` as before and is fully isolated from the system switch.

To start your own, copy `private-stub` into a new repository named like this one with `-private` on the end, next to it on the same host, and edit it.

## Setting up a machine

```sh
git clone <your fork> ~/.local/share/dotfiles-flake
sh ~/.local/share/dotfiles-flake/bootstrap
```

The bootstrap installs Nix if it is missing, signs in to GitHub with an SSH key so the private repository can be fetched, and runs `dot switch`. Run from elsewhere, `sh bootstrap <repo url>` clones the repository to `$DOTFILES_DIR` (default `~/.local/share/dotfiles-flake`) first.

## Infisical projects and Nomad

`private.infisical` names the one Infisical project whose keys the session env carries. On a machine with `secrets = "infisical"`, two more keys in the entry give its user commands that read from other projects when they run. Both work on Linux and macOS, are installed by home-manager for that user only, and do nothing when the entry leaves them out.

```nix
private.infisicalProjects.<alias> = {
  projectId = "<project id>";
  environment = "<environment slug>";
};
private.nomad = {
  address = "http://nomad.example.com:4646";
  token = { project = "<alias>"; path = "/<folder>"; key = "<secret name>"; };
};
```

| Option | Is |
|--------|----|
| `private.infisicalProjects.<alias>.projectId`, `.environment` | the project and the environment slug |
| `private.infisicalProjects.<alias>.path` | the folder to read when the command names none. Optional, `/` by default. |
| `private.nomad.address` | the Nomad API address, used when `NOMAD_ADDR` is unset or empty |
| `private.nomad.token.project`, `.key` | the alias and the secret that holds the Nomad token |
| `private.nomad.token.path` | the folder that holds the secret. Optional, the alias's path by default. |
| `private.nomad.package` | the nixpkgs attribute of the CLI. Optional, `nomad_2_0` by default. |

`infisical-project <alias> <args>` logs in with the machine identity in `~/.config/infisical/machine.env` and runs `infisical <args>` against that project and environment. The identity needs access to each project. For example:

```sh
infisical-project <alias> secrets get <KEY> --plain
infisical-project <alias> run -- <command>
```

The command under `run` gets the project's secrets, without `INFISICAL_TOKEN` or the machine identity's client id and secret. `run` comes right after the alias, or after `secrets-manager`. Between `run` and `--` go only long options, with each value after `=`, as in `run --path=/<folder> --watch -- <command>`. The command comes after `--`, and its name cannot start with `-` or contain `=`. Every other form except `run --help` is refused before the login, `run --command` included, so use `run -- sh -c '<commands>'` for a shell line. `agent-proxy` is refused too, because the commands it starts would inherit the token.

`nomad` reads the token through `infisical-project` on each run and passes it to the real CLI in its environment, never in an argument or a file. If `NOMAD_TOKEN` is set, the wrapper uses it and does not ask Infisical, so `NOMAD_TOKEN= nomad fmt` runs offline without a token. A non-empty `NOMAD_ADDR` also wins, and the token then goes to that address. An empty `NOMAD_ADDR` counts as unset.

nixpkgs marks Nomad unfree and the public cache does not hold it, so the first switch compiles it.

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

The home-manager side of the same machine stays on `dot switch`, run as the owner. Owner and CI users are separate accounts with their own groups and 700 homes. Rootless Docker is per user: `ciUser.rootlessDocker` (on by default) and `owner.rootlessDocker` (off by default) each start a daemon with its own socket and data. There is no docker group and no root Docker, so neither user can reach the other's containers.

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

`nixos-rebuild switch` does not restart user services, so after a switch that changes the runners or their Dockerfile, restart them as root with `systemctl --user -M <ci user>@ restart 'github-runner-*'`. A restart starts a fresh container from the image, which builds first if the Dockerfile changed.

Each job runs in a container created from the image for that job alone, with `run.sh --once`, and removed when it exits. The next job gets a new container, so keys, `~/.docker/config.json` and packages installed with `sudo` in one job are gone for the next. Only the registration persists, mounted read only. A job can still read the runner's credentials while it runs, so use a runner only for repositories whose workflows you trust.

If the runner exits without having started a job, the unit fails and systemd starts it again after 30 seconds, backing off to 30 minutes. A completed job resets the backoff. If only some of the registration files are present, the unit fails and stays stopped, naming the missing files, until a new registration token is written and the unit restarted as above.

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
| `check` | Runs `nix flake check` with the private repository. |

`--machine` defaults to the short hostname. `--private` takes any flake reference, and `--private stub` uses `private-stub`. Without it, dot derives the private repository from the checkout's `origin`, so `git@github.com:you/dotfiles.git` gives `git+ssh://git@github.com/you/dotfiles-private`. `--build-host` evaluates and builds on another machine over SSH and copies only the result back, and `--build-host local` builds here even when the active generation names a build host. `DOTFILES_MACHINE`, `DOTFILES_PRIVATE` and `DOTFILES_BUILD_HOST` set the same three, and `DOTFILES_FLAKE` points dot at another checkout.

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
tools/flake-checks run stub-headless secrets
```

`plan` prints the groups and the machines whose derivations differ from the base. It lists every machine when `flake.lock` or another shared file changed. `run` takes the names of machines and groups. The `Flake checks` workflow uses both on each pull request, and runs every machine each night. `Flake checks result` passes only when all of its jobs did.

`git config core.hooksPath .githooks` turns on the pre-commit hook, which runs gitleaks on staged changes.

## License

MIT
