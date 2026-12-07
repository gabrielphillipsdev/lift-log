# Lift Log v2

Lift logging from a Garmin watch with the phone never touched, synced through a homelab API.

| Folder | What it is |
| --- | --- |
| `api/` | FastAPI + SQLite: the single source of truth. Also serves the PWA. |
| `pwa/` | The phone app / dashboard (served at liftlog.gabrielphillips.dev). |
| `watch/` | Connect IQ watch app for the Vivoactive 5 (sideloaded). |
| `garmin-pull/` | Pulls daily calories and activities from Garmin Connect; pushes 7-day weight back. |
| `deploy/` | docker compose + deploy notes for prd-dkr01 and the inf-edge01 Caddy block. |

The files in the repo root are the original single-file PWA (GitHub Pages). They stay until the new
app is confirmed working, then get removed.

---

# Lift Log — install as a home-screen app

Seven files. No build step, no dependencies, no server code.

## Deploy with GitHub Pages

1. Create a new **public** repo named `lift-log`.
2. Upload every file in this folder to the repo root (not in a subfolder).
   `index.html` must sit at the top level.
3. Repo **Settings → Pages**. Under "Build and deployment", set
   Source = *Deploy from a branch*, Branch = `main`, Folder = `/ (root)`. Save.
4. Wait ~1 minute. Your URL is `https://<your-username>.github.io/lift-log/`.

## Add the icon to your phone

**iPhone (Safari — must be Safari, not Chrome):**
Open the URL → Share button → *Add to Home Screen* → Add.

**Android (Chrome):**
Open the URL → ⋮ menu → *Install app* (or *Add to Home screen*).

It launches fullscreen with no browser bar and works offline after the
first load, because `sw.js` caches everything locally.

## Updating it later

Replace `index.html` in the repo and bump `CACHE = "liftlog-v5"` in `sw.js`
to a new value (v6, v7...). Without that bump the service worker keeps
serving the old cached copy and your changes won't appear.

## Your data

Training data lives in your phone's browser storage, tied to the site
origin — not in the repo, not on GitHub. Nobody else can see it, and it
does not sync between devices.

Clearing site data, "Clear browsing data", or deleting the home-screen
icon can wipe it. Use **Settings → Export everything as CSV** periodically.
The export re-imports through the import box, so a backup is a real
restore path.
