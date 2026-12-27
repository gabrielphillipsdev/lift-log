# Deploying Lift Log v2

**Big picture:** one container (`liftlog-api`) serves the API *and* the PWA from the same address, so the
phone app never needs cross-site permissions and your history isn't on a public GitHub Pages URL.
Data lives in one SQLite file at `/opt/liftlog/data/liftlog.db`, which the PBS job backs up with the CT.

## First deploy (prd-dkr01)

```bash
git clone https://github.com/gabrielphillipsdev/lift-log /opt/liftlog/src   # the code
mkdir -p /opt/liftlog/data /opt/liftlog/garmin-tokens                       # data + Garmin tokens live outside the code
chown 10001 /opt/liftlog/data && chown 10002 /opt/liftlog/garmin-tokens      # containers run as non-root users
cd /opt/liftlog/src && docker compose -f deploy/docker-compose.yml up -d --build api
docker exec liftlog-api python -m app.admin add-user gabe      # prints the token ONCE -> Bitwarden
docker exec liftlog-api python -m app.admin seed-gabe gabe     # Dec 7 program + starting numbers
```

## Updating

```bash
cd /opt/liftlog/src && git pull && docker compose -f deploy/docker-compose.yml up -d --build api
```

## Read-only key (for the TV's gym page)

```bash
bash /opt/liftlog/src/deploy/make-read-key.sh     # as root on prd-dkr01; shows no key
```
It may ask `GET /api/sets`, `/api/program` and `/api/watch/bootstrap`; everything else answers 403. A route may be read with it
only when it says `Depends(reader)`; `Depends(user)` refuses it. No read-only key stored = the feature is off.

## Tests

```bash
cd api && pip install -r requirements.txt pytest httpx && python -m pytest tests
```

## Public address (inf-edge01 Caddy)

```
liftlog.gabrielphillips.dev {
    reverse_proxy prd-dkr01:8090
}
```
Cloudflare: `liftlog` A record -> inf-edge01, same as nugtv. Connect IQ needs this real HTTPS cert.

## Garmin pull (after the API is up)

```bash
echo "LIFTLOG_TOKEN=<your token>" > /opt/liftlog/garmin.env && chmod 600 /opt/liftlog/garmin.env
docker compose -f deploy/docker-compose.yml --profile garmin run --rm -it garmin-pull python pull.py login   # you type email/pw/MFA
docker compose -f deploy/docker-compose.yml --profile garmin up -d --build garmin-pull
```
Egress for this container should be limited to Garmin's domains (connect.garmin.com, sso.garmin.com,
connectapi.garmin.com) plus the API; see the runbook for the firewall rule.

## Second user

`docker exec liftlog-api python -m app.admin add-user gwen` then `seed-blank gwen`. She signs into the PWA
with her own token and pastes it into the watch app's Connect IQ settings.
