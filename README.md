# Alpina

A home for configuring all of my homelab containers on a Debian Linux machine.
This assumes a Debian Linux machine with Docker and Docker Compose installed.

My particular setup is based on a [jailmaker](https://github.com/Jip-Hop/jailmaker) container
running on top of TrueNAS SCALE, separating all the docker stuff from the appliance.

# Notes

## Monitoring
The monitoring stack is set up to monitor all the containers and the host.

This is a work in progress, Grafana is set up with grafanalib, a Python library that generates Grafana dashboards.
The dashboards are generated from Python scripts in 
[grafana_config/dashboards](roles/alpina/templates/services/monitoring/grafana_config/dashboards).

This requires a custom grafana image, which is built from the 
[Dockerfile](roles/alpina/templates/services/monitoring/Dockerfile).

This also means it has to be manually rebuilt whenever the dashboards are updated.
From the services/monitoring directory, run:
```bash
docker compose up -d --build --force-recreate grafana
```

## IPv6
The current configuration is designed to work with IPv6. 
However, because of how (not properly) I'm doing the subnetting 
from the host's network, NDP doesn't work.
This means that container IPs are not accessible from other hosts on the local network.
I simply have a static route on my router to the container subnet, 
that uses the IP of this host as the gateway.

This is a limitation of my current ISP, I only have a single /64 subnet for my lab network.
I'd like to get a /56 or /48, perhaps using Hurricane Electric's tunnel broker.
*Sigh* ISPs being stingy with the 2^48 prefixes they're afraid of running out of.

## Upgrading Postgres
Upgrading the postgres container for a given stack requires a dump and restore.

After making a snapshot or backup of postgres data directory,
in the compose directory for a given stack, run the following commands:
```bash
docker compose down
docker compose up -d <db_service>
docker compose exec -it <db_service> pg_dumpall -U <db_user> | tee /tmp/dump.sql
docker compose down

rm -r <postgres_data_dir>/*  # as root
# Edit the docker-compose.yml file to use the new postgres image
docker compose up -d <db_service>
# For some reason, compose exec doesn't like the input redirection
docker exec -i <db_container_name> psql -U <db_user> < /tmp/dump.sql
docker compose up -d
rm /tmp/dump.sql
```

Additionally, if upgrading from postgres <= 13, it is necessary to upgrade the
password hashes. This can be done by running the following command:
```bash
docker compose exec -it <db_service> psql -U <db_user> -c "\password"
```

## Nextcloud
Nextcloud requires some additional work to set up notify_push.

- Initially, comment out the notify_push service in the docker compose.
- Set up nextcloud and install the Client Push (notify_push) app.
- Uncomment the notify_push service in the docker compose and `up -d` the stack.
- ```bash
  docker compose exec app ./occ notify_push:setup https://nc.<domain>/push
  ```

I should probably get around to automating this at some point.

## Authentik OIDC email verification

The shared OAuth2 blueprint reports an email as verified only when the user's
current email exactly matches their `alpina_verified_email` attribute. Only
administrators or a successful email verification flow should set this
attribute. Authentik's built-in email scope and forward-auth providers are
unchanged.

To backfill existing users whose addresses you already trust, run this **once
per Authentik instance**, from `~/alpina/services/authentik`. It records the
current addresses of internal and external users, excluding service accounts
and users without an email. It does not send verification mail.

```sh
docker compose exec -T worker ak shell <<'PY'
from django.db import transaction
from authentik.core.models import User, UserTypes

with transaction.atomic():
    users = User.objects.filter(
        type__in=[UserTypes.INTERNAL, UserTypes.EXTERNAL]
    ).exclude(email="").select_for_update()
    updated = 0
    for user in users:
        if user.attributes.get("alpina_verified_email") != user.email:
            user.attributes["alpina_verified_email"] = user.email
            user.save(update_fields=["attributes"])
            updated += 1
print(f"Recorded verified email addresses for {updated} users.")
PY
```

Do not rerun this as a routine job: it would mark new or changed addresses
verified without checking mailbox ownership. For new users or changed
addresses, verify mailbox ownership before setting the attribute. The existing
enrollment email stage does not populate it.

## Dawarich

The services playbook deploys Dawarich to `~/alpina/apps/dawarich`, at
`https://dawarich.cazzzer.com` in production and `https://dawarich.lab.cazzzer.com`
in staging. The hostnames must resolve to the corresponding Traefik instance.
Sidekiq runs inside the web process; PostGIS and Redis have no published ports.

On first start, the app replaces the seeded `demo@dawarich.app` administrator's
default password before serving requests. Retrieve
`vault_dawarich_initial_admin_password` from the shared `group_vars/alpina/vault.yml`
through the usual `alpina` vault workflow. Change the
account email and password after signing in; restarts leave changed credentials
alone. SMTP is not configured.

Use **Authentik** on the login page to sign in as a member of `admins` or `users`.
New OIDC users are provisioned on first login. To link an existing account,
the matching email must be verified in Authentik. Dawarich then asks for the
existing Dawarich password to confirm the link. SMTP is needed only for
Dawarich's optional email fallback.

Before upgrading, review the [Dawarich update guide](https://dawarich.app/docs/self-hosting/updating/)
and back up PostgreSQL along with the files under `/mnt/dock/dawarich`. Keep the
vault: changing `SECRET_KEY_BASE` can make encrypted data unreadable.

## Immich

At `https://immich.<domain>`, members of `admins` or `users` can use **Sign in
with Authentik** on the web or from the Immich mobile app. To keep an existing
Immich library and account, sign in with the existing credentials first and link
OAuth in **Account Settings**. The deployment manages the OAuth settings through
the server environment; local login is not disabled.
