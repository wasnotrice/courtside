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
`courtside.fly.dev`, and device tokens keep strangers out, but any valid token can read
and change everything in the organization, students' names included. Sign-in (phase 4
in the plan) comes before anyone else uses it.

## First deploy

Run these from the repository root, in your own Fly organization. If the name
`courtside` is taken, pick another and change `app` and `PHX_HOST` in `fly.toml`.

```sh
fly apps create courtside --org personal
fly volumes create courtside_data --app courtside --region ord --size 1
fly storage create --app courtside --name courtside-backups   # sets BUCKET_NAME and AWS_* secrets
fly secrets set --app courtside SECRET_KEY_BASE="$(openssl rand -base64 48)"
fly deploy --ha=false
```

`--ha=false` matters: by default Fly starts two machines, and SQLite allows only one.

Then create the school. Programs, teams, seasons and the roster are set up in the app.

```sh
fly ssh console -C '/app/bin/courtside eval "Courtside.Release.create_organization(\"Central High\")"'
```

Then set up each phone, below.

## Setting up phones

Each phone gets its own device token. Create one, named so you'll recognize it:

```sh
fly ssh console -C '/app/bin/device create "Scorer iPhone"'
```

It prints a link, `https://courtside.fly.dev/#token=…`, once; the server keeps only a
hash. Send it privately: anyone with the link can use Courtside as that phone.

On the phone, open `https://courtside.fly.dev`, add it to the home screen, and open it
from there. It says "This phone isn't set up": paste the link and tap **Set up this
phone**. (On an iPhone the home-screen app keeps its own storage, apart from Safari's,
so opening the link in Safari would set up Safari, not the app.) On a phone that uses
the browser itself, opening the link does it.

```sh
fly ssh console -C '/app/bin/device list'              # names, ids, last used
fly ssh console -C '/app/bin/device revoke <device id>'
```

Revoking takes effect at once: the phone's next sync is refused and it asks to be set
up again, keeping any changes it hasn't synced. Give it a new link and they sync. A
token unused for 365 days expires. With more than one organization, `create` takes the
organization's id after the name.

**Check the backup works** before relying on it: restore it to a scratch file on the
machine and check that the file is there.

```sh
fly ssh console -C 'litestream restore -config /app/litestream.yml -o /tmp/check.db /data/courtside.db'
fly ssh console -C 'ls -l /tmp/check.db'
```

## Deploying a change

```sh
fly deploy
```

The server is down for a few seconds while the machine restarts. Phones keep recording
and sync when it's back.

## Watching it

```sh
fly status
fly logs          # Phoenix and Litestream both log here
```

`/api/health` answers when the server is up and can reach its database. Fly checks it
every 30 seconds.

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
fly volumes create courtside_data --app courtside --region ord --size 1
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
