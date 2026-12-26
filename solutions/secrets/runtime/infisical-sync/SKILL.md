---
name: infisical-secrets
description: Where secrets and env vars live on this machine. Use it BEFORE any task needs an API key, token, password, connection string or other credential, before writing a .env, credentials, config or key file, before asking the human to paste a secret, and when a command fails for a missing env var. Secrets come from Infisical; never put them on disk or in chat.
---

# infisical-secrets: credentials come from Infisical

The human keeps secrets in **Infisical** (app.infisical.com), which they edit from the web or their
phone. A background service syncs one project's folder to `~/.config/dotfiles/env.sh` within about 10
seconds. Whether your shell loads that file depends on the machine and on how the shell started, so
check what you have instead of assuming it.

Access differs by machine, and some identities can change or delete secrets. Do not write, change or
delete a secret unless the task says so. To get a new one, ask the human as described below.

## Rules

1. **Check Infisical first.** Before asking for any credential, check whether it already exists (see
   "Finding out what you have" below). Look under likely names too (e.g. `OPENAI_API_KEY`, `OPENAI_KEY`).
2. **Never write secrets to disk.** Do not create or edit `.env`, `.env.local`, `credentials.json`,
   `~/.netrc`, `~/.npmrc` tokens, key files, or config files that contain secret values. Do not hardcode
   secrets in code, scripts, systemd units, shell rc files or Claude settings.
3. **Never ask the human to paste a secret into chat.** Ask them to add it to Infisical instead.
4. **Never print secret values.** Check that a variable is set, never what it contains. No `echo $KEY`,
   no bare `printenv KEY`, no `cat ~/.config/dotfiles/env.sh`, no `env | grep`.
5. **Give a command only the secret it needs.** Fetch it by name for that one command, as shown under
   "Using one secret". Never run a command, a shell or an agent through `infisical-project <alias> run`,
   `infisical-exec` or `infisical run`, because they hand over every secret in the folder. The only
   exception is the captured `infisical-exec printenv` line in way 5. Do not source `env.sh` either.
6. **Never trace a shell that has secrets.** Tracing prints values, so use no `bash -x`, `bash -v`,
   `set -x` or `SHELLOPTS`, on the command line or inside a script. To trace a script, start it without
   secrets:

       env -i HOME="$HOME" PATH="$PATH" bash -x <script>

7. If a tool insists on a file, look for an env var it reads instead (most frameworks and docker compose
   accept them). If a file truly is the only way, ask the human before writing it, and make sure it is
   gitignored.

## Finding out what you have

Names only, never values:

    # which names are synced to this machine
    grep -o '^export [A-Za-z_][A-Za-z0-9_]*' ~/.config/dotfiles/env.sh | cut -d' ' -f2

    # does the current shell hold one that is not empty
    [ -n "${OPENAI_API_KEY:+x}" ] && echo set || echo missing

    # which credentials the machine declares, and whether each is present
    dotfiles-credential audit

    # which projects this machine can read by alias (prints them in its usage error)
    infisical-project

A name can be synced while your shell does not hold it. `missing` from the second command says nothing
about whether the secret exists. `infisical-project` is installed only on machines that name projects for
it, so "command not found" is a normal answer.

## Using one secret

Try these in order, and go on to the next when one does not apply or gives nothing. `KEY` stands for the
secret's name and the variable the command reads.

1. If the shell already holds it, run the command as it is.
2. If `dotfiles-credential audit` lists it, name the credential and the variable. When the credential is
   unavailable, the command still runs, without the variable.

       dotfiles-credential run --env <credential>=KEY -- <command>

   To test this way, look at the exit code of:

       dotfiles-credential run --env <credential>=KEY -- sh -c '[ -n "${KEY-}" ]'

3. If `infisical-project` has an alias for the project that holds the secret, fetch the one name through
   it. The aliases can name other projects than the synced one. Add `--path=/<folder>` after `get KEY`
   for another folder.

       ( KEY=$(infisical-project <alias> secrets get KEY --plain --silent) && [ -n "$KEY" ] && export KEY && <command> )

4. For a name in the synced project, try the CLI's own login. Take the three values from
   `~/.config/infisical/project.json`, which holds no secrets.

       ( KEY=$(infisical secrets get KEY --plain --silent --projectId=<projectId> --env=<environment> --path=<path>) && [ -n "$KEY" ] && export KEY && <command> )

5. For a name in the synced project, and only where `infisical-project` is not installed, capture the one
   name from `infisical-exec`. The other names then exist only inside that short process.

       V=$(infisical-exec printenv KEY) && [ -n "$V" ] && KEY="$V" <command>; unset V

   Use exactly this line, and put nothing but `printenv KEY` after `infisical-exec`. The line exits 0 even
   when the name is missing or the command fails, because `unset` comes last. To test this way, use
   `echo held` as the command and see whether it prints.

Keep the test for an empty value in ways 3 to 5, because the CLI can exit 0 with no output for a name that
does not exist. Keep the parentheses in ways 3 and 4 and the `unset` in way 5, because they stop the value
from staying in your shell. To test way 3 or 4, use `true` as the command and look only at the exit code.

If a synced name comes back empty, it may be a declared credential that is not in Infisical, so look for its
variable in `dotfiles-credential audit`. If none of these ways works, you cannot fetch that name on this
machine. Say so, and ask the human to add an alias for the project that holds it to
`private.infisicalProjects` in the machine's private entry. For a synced name, that is the project in
`project.json`. Do not run the command with the whole folder instead.

## When a secret is missing

Do not mention a form or a link until step 1 has printed one. The phone form runs only on machines where
it is set up. A printed link shows that the form runs on this machine, not that the phone can open it, so
always give the web app way too.

1. Run the request first, before you tell the human anything. Use the conventional name for the tool (what
   its docs or the code read), in UPPER_SNAKE_CASE, and say what the value is and where to get it:

       infisical-ask STRIPE_SECRET_KEY "Stripe test-mode secret key: Stripe → Developers → API keys"

   If it says the name is already set, nothing is missing: go back to "Using one secret". For rotating an
   existing value, add `--replace`.
2. Ask for the Infisical web app, and be exact:

   > Please add `STRIPE_SECRET_KEY` in the Infisical web app: project `<projectId>`, environment
   > `<environment>`, path `<path>`. <What the value is and where to get it.>

   For a rotation, say "update" instead of "add". If step 1 printed a link, put it in the same message as
   the quicker way, and say that it works only on the tailnet, expires in 30 minutes and may not open on
   the phone. If it printed no link, do not mention the form. If it refused the name, correct the name and
   run step 1 again.

   Take all three from `~/.config/infisical/project.json`, which holds no secrets. Machines can use
   different projects, so never leave the project out. If you know its name, give that too. If there is no
   `project.json`, Infisical isn't set up here: say so instead.
3. Send the same request with the `PushNotification` tool as well, which reaches their phone when Remote
   Control is connected. Load the tool with ToolSearch if it is deferred.
4. Wait with `infisical-ask --wait STRIPE_SECRET_KEY` as a **background** command (run_in_background). It
   works without the form, because it only watches for the name to sync here, which takes about 10 seconds
   after the human saves it. For a rotation it returns at once, because the old value is already there, so
   ask the human to tell you when the new one is in. It gives up after 15 minutes with exit 2. Then the
   request still stands, so end your turn and check again when the human replies. If they want the form and
   the link has expired, run step 1 again for a new one. Meanwhile continue with work that doesn't need the
   secret, or end your turn. Then use it as shown under "Using one secret".

If the name is still missing after the human added it, see Troubleshooting.

Do not work around a missing secret by generating a placeholder, using a hardcoded test key, or
creating a local file "for now".

## Other secret sources

A credential a solution declares is resolved through the machine's local store first (the keyring
item `service=dotfiles account=NAME`, the login Keychain, or a 0600 file on a headless box), then
Infisical. `dotfiles-credential audit` lists each one by name and says where it came from, never its value. New
secrets go in Infisical. If this machine has no `~/.config/infisical/machine.env` or no
`~/.config/infisical/project.json`, Infisical isn't set up here: say so instead of falling back to files.

## Long-running services

Run user services with secrets through the wrapper, which injects the whole synced folder and restarts the
process when a secret changes in Infisical. Way 5 above is its only other use:

    ExecStart=%h/.local/bin/infisical-exec <command> [args...]

## Troubleshooting

    systemctl --user status dotfiles-session-env secret-inbox
    journalctl --user -u dotfiles-session-env -u secret-inbox -n 20 --no-pager

- "not a member of this project": the machine identity needs to be added to the project
  (project → Access Control → Machine Identities → Assign Existing, role Viewer). Ask the human.
- The inbox form says the write was refused: the inbox identity (the credentials `infisical/inbox-client-id` and `infisical/inbox-client-secret`) needs
  write access to the project's environment. Ask the human; never read or print that file.
- "Invalid credentials": the identity's client secret in `~/.config/infisical/machine.env` is wrong or
  revoked. Ask the human to update that file themselves; never read or print it.
- Project, environment and path come from the machine's entry in the private repo, rendered into
  `~/.config/infisical/project.json` (`projectId`, `environment`, `path`). That file holds no secrets and
  is safe to read. `machine.env` holds only the identity; project keys in it are ignored. A machine
  without `project.json` has no Infisical project: ask the human to add one to its private entry.
