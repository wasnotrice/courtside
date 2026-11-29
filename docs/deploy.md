# Deploying Courtside

Courtside runs on Fly.io as one machine in Chicago (`ord`). The decisions behind this
are in the "Hosting" section of [`games-plan.md`](games-plan.md) and
[ADR 0002](adr/0002-sqlite-and-litestream-on-one-fly-machine.md).

- **One image** (`Dockerfile`): Phoenix serves the API, the socket and the web app
  from one address, so there's no CORS and the socket's origin is the page's own.
- **The database** is a SQLite file on a Fly volume, `/data/courtside.db`.
- **Litestream** runs the server as its child process (`server/rel/overlays/bin/`).
  It streams every change to a Tigris bucket, and on a machine whose volume is empty it
  restores from the bucket before the server starts.
- **Boot** migrates the database, then starts Phoenix. If the volume was empty, it
  also gives every organization a new data id, so phones pull from scratch rather than
  trust cursors that may be ahead of the restored data.

**Only the coach and one trusted scorer, for now.** A deploy is public at
`courtside-app.fly.dev`, and device tokens keep strangers out, but any valid token can read
and change everything in the organization, students' names included. Sign-in (phase 4
in the plan) comes before anyone else uses it.

## First deploy

Run these from the repository root, in your own Fly organization. The app is
`courtside-app` (`courtside` was taken). To use another name, change `app` and
`PHX_HOST` in `fly.toml` and the names below; Tigris bucket names are global too.

```sh
fly apps create courtside-app --org personal
fly volumes create courtside_data --app courtside-app --region ord --size 1
fly storage create --app courtside-app --name courtside-app-backups   # sets BUCKET_NAME and AWS_* secrets
fly secrets set --app courtside-app SECRET_KEY_BASE="$(openssl rand -base64 48)"
fly deploy --ha=false
```

`--ha=false` matters: by default Fly starts two machines, and SQLite allows only one.

`fly volumes create` warns that a volume is pinned to one physical host and suggests
two or more per application. Answer yes (or pass `--yes`): a second volume would need a
second machine, which SQLite can't share. Litestream's backup is what covers losing that
host. A new volume and a redeploy restore the data (see "Backups and restoring"), with
the app down meanwhile, while phones keep recording offline.

Check it's up. `fly logs` should show Litestream finding no backup and starting fresh,
then the migrations, then Phoenix.

```sh
curl https://courtside-app.fly.dev/api/health    # ok
```

Then create the school, in a shell on the machine. Programs, teams, seasons and the
roster are set up in the app.

```sh
fly ssh console
# then, on the machine:
/app/bin/courtside eval 'Courtside.Release.create_organization("Central High")'
```

Commands with arguments are easiest in that shell: `fly ssh console -C` takes one
string, and nested quotes in it are fragile.

**Check the backup works** before relying on it: restore it to a scratch file, in a
shell on the machine (`fly ssh console`).

```sh
litestream restore -config /app/litestream.yml -o /tmp/check.db /data/courtside.db; echo "exit $?"
ls -l /tmp/check.db /data/courtside.db
litestream ltx -config /app/litestream.yml /data/courtside.db
rm /tmp/check.db
```

A successful restore prints nothing, so look for `exit 0` and a restored file about the
size of the live one. A missing backup or bad credentials print `Error: …` and exit 1.
`ltx` lists the backup files in the bucket, the newest written within seconds of the
last change.

Then set up each phone, below.

## Setting up phones

Each phone gets its own device token. Create one in a shell on the machine
(`fly ssh console`), named for the person and the phone, so you can find it in the list
when one needs revoking:

```sh
/app/bin/device create "Maria's iPhone"
```

It prints a link, `https://courtside-app.fly.dev/#token=…`, once; the server keeps only a
hash. Send it privately: anyone with the link can use Courtside as that phone.

**Use Courtside from the home screen, not a browser tab.** Safari erases a site's
stored data, the token and any unsynced changes included, after 7 days of browsing
without a visit; home-screen apps are exempt, are likelier to get storage that's kept
when the phone is low on space (the Sync tab's "Storage" line says), and open full
screen with no signal.

On an **iPhone**:

1. Open `https://courtside-app.fly.dev` in Safari.
2. Share → **Add to Home Screen**, then open Courtside from the home screen.
3. It says "This phone isn't set up". Paste the link and tap **Set up this phone**. The
   status pill turns to "All saved".

The home-screen app keeps its own storage, apart from Safari's, so opening the link in
Safari sets up Safari, not the app. A phone already set up in Safari can switch: check
Safari says "All saved", then add Courtside to the home screen and paste the same link
there (a link works more than once). From then on use only the home-screen app.

On **Android**, open the link in Chrome, then **Install app** (or Add to home screen)
from Chrome's menu. The installed app shares Chrome's storage, so it stays set up.

```sh
/app/bin/device list                 # names, ids, last used
/app/bin/device revoke <device id>
```

Revoking takes effect at once: the phone's next sync is refused and it asks to be set
up again, keeping any changes it hasn't synced. Give it a new link and they sync. A
token unused for 365 days expires. With more than one organization, `create` takes the
organization's id after the name. A failed command exits with status 1.

## People

Sign-in isn't live yet (docs/games-plan.md, "Phase 4: sign-in"), but people and their
roles can be set up ahead of it, in a shell on the machine (`fly ssh console`):

```sh
/app/bin/user create ana@example.com "Ana Díaz" --org-admin   # can create programs, administers all
/app/bin/user create maria@example.com "Maria O'Neil"
/app/bin/user grant maria@example.com "Girls' basketball" coach games
/app/bin/user list
/app/bin/user invite maria@example.com   # another 7 days to sign in
```

Creating a user invites them: once sign-in is live, they can sign in for 7 days (until
they first do). `invite` restarts the 7 days for someone who didn't sign in in time.

Roles are per program and combine: `admin` (people and devices), `coach` (all the
program's data), `games` (games and plays) and `practice` (drill runs and results). A
program is named by its id or its exact name. Until launch, the pilot's devices have no
user and keep full access.

## Email for sign-in codes

Users sign in with a six-digit code emailed through Postmark. Until it's set up, the
server runs as usual but refuses to send codes ("Email isn't set up yet"), and no code
is ever written to the logs. Set it up once:

1. **A Postmark account and server.** Create an account at postmarkapp.com, then a
   Server (its default "Transactional" stream is the one used). New accounts send only
   to addresses on your own domain until Postmark approves them; request approval
   before inviting anyone else.
2. **Your sending domain.** In Sender Signatures, add your domain. Postmark shows two DNS
   records to add where the domain's DNS is hosted: a DKIM `TXT` record and a
   Return-Path `CNAME` (`pm-bounces`). Add both and wait for Postmark to verify them.
3. **The secrets.** With the server's API token (Server → API Tokens) and an address on
   that domain:

   ```sh
   fly secrets set --app courtside-app POSTMARK_API_KEY=<server API token> MAIL_FROM_ADDRESS=courtside@<your domain>
   ```

   Setting secrets restarts the machine. Until `MAIL_FROM_ADDRESS` is set, the sender
   is the placeholder `courtside@example.com`, which Postmark refuses.
4. **Check it:** create yourself a user (`/app/bin/user create`), open the app, sign
   in with your email, and look for the code.

## Deploying a change

**Merging to main deploys.** CI (`.github/workflows/tests.yml`) runs the tests on every
push to main and, once they all pass, deploys with `flyctl deploy --remote-only
--ha=false`, then checks `/api/health`. On boot the release runs any new migrations, so
merging a migration runs it against the real data: review migrations as carefully as a
manual deploy.

The server is down for a few seconds while the machine restarts. Phones keep recording
and sync when it's back.

CI needs a deploy token for the app, once. This makes one scoped to `courtside-app` and
stores it as the repository's `FLY_API_TOKEN` secret without printing it:

```sh
fly tokens create deploy --app courtside-app | gh secret set FLY_API_TOKEN --repo wasnotrice/courtside
```

To revoke it, `fly tokens list --app courtside-app` and `fly tokens revoke <id>`, then make
a new one the same way.

To deploy by hand, from an up-to-date main:

```sh
fly deploy
```

## Watching it

```sh
fly status
fly logs          # Phoenix and Litestream both log here
```

`/api/health` answers when the server is up and can reach its database. Fly checks it
every 30 seconds.

On a brand-new or just-restored database, one `Exqlite.Connection … database is
locked` error at boot is expected: the connection pool opens several connections to
the new file at once, and one retries. It's not a problem unless it repeats.

## Backups and restoring

There are two layers:

- **Litestream** streams each change to the bucket within seconds. It keeps a daily
  snapshot for a week (`server/rel/overlays/litestream.yml`), so a restore can go back
  to any point in that week.
- **Fly volume snapshots**, taken daily by Fly and kept for 5 days by default.

**If the volume is lost or corrupted:** create a new, empty volume with the same name
and restart the machine. Boot restores the latest data from the bucket and gives each
organization a new data id. The last few seconds of writes may be missing; phones pull
everything again, so anything they had synced but the restore lacks disappears from them
too.

```sh
fly volumes create courtside_data --app courtside-app --region ord --size 1
fly machine destroy <old machine id> --force    # the one attached to the old volume
fly deploy --ha=false
```

**To look at an earlier point,** for example before a bad change, restore it to a
scratch file with `-timestamp`:

```sh
fly ssh console -C 'litestream restore -config /app/litestream.yml -timestamp 2026-12-01T18:00:00Z -o /tmp/restore.db /data/courtside.db'
```

Putting an earlier point back in place isn't scripted yet. The live file can't be
swapped while Litestream and Phoenix have it open, so it needs a maintenance step;
work it out before the first time it's needed, not during it. Afterward, run
`Courtside.Release.after_restore` so phones pull from scratch.

## Upgrading pinned versions

The `Dockerfile` pins Elixir, Erlang, Debian, Node and Litestream. Litestream's download
is checked against the SHA-256 from the release's `checksums.txt`; when bumping the
version, update the checksum from that file too.
