---
name: add-self-hosted-app
description: Add or wire up a self-hosted Docker Compose app in Alpina. Use when asked to add a homelab app, deploy a new app stack, or integrate that stack with Alpina's storage, Traefik, Authentik, or Ansible Vault.
---

# Add a self-hosted app to Alpina

Run commands from the repository root. Alpina manages a Debian Docker host with Ansible; `site.yml` prepares the host, while `services.yml` deploys both the shared infrastructure and the apps. Adding an app normally changes the `alpina` role, not host provisioning.

## Choose a model

Read the app's upstream self-hosting docs. Confirm its image and supported version/host architecture, internal port, external URL, dependencies, persistent data paths and ownership, and first-run setup. Establish who should have access and whether it needs native login, SSO, or no public route. Don't assume a new app should be exposed.

Use the closest existing stack as a starting point:

| Example | Pattern to reuse |
| --- | --- |
| [n8n](../../../roles/alpina/templates/apps/n8n/compose.yml.j2) | Single HTTP service with Traefik, a domain-derived URL, and persistent bind mounts |
| [Dawarich](../../../roles/alpina/templates/apps/dawarich/compose.yml.j2) | App with private PostGIS and Redis, health checks, env files, and a static startup script |
| [Syncthing](../../../roles/alpina/templates/apps/syncthing/compose.yml.j2) | Authentik forward auth on the web route; don't copy host networking unless the app requires it |
| [Minecruft](../../../roles/alpina/templates/apps/minecruft/compose.yml.j2) | Published TCP/UDP ports for a non-HTTP protocol, separately from the web route |
| [Jellyfin](../../../roles/alpina/templates/apps/jellyfin/compose.yml.j2) | Passthrough devices for hardware acceleration (intel iGPU) |

## Wire the stack

1. Create `roles/alpina/templates/apps/<slug>/compose.yml.j2`. Keep related config and scripts in the same directory. Add `<slug>` to the `collection: apps` stack list in [`roles/alpina/tasks/main.yml`](../../../roles/alpina/tasks/main.yml); a directory alone is not deployed. This list is shared by staging and production. If rollout must remain staging-only across future deploys, make that logic explicit rather than relying on where you first run the playbook.
2. Follow the [stack deploy task](../../../roles/alpina/tasks/deploy_compose_stack.yml): it renders `.j2` files with the suffix removed, copies static files as `0644`, and runs Compose from `{{ alpina_svc_path }}/apps/<slug>` (normally `~/alpina/apps/<slug>`). Reference the rendered filenames in Compose. A copied script isn't executable by default; invoke it with its interpreter if appropriate. Put persistent app and database files under `{{ base_volume_path }}/<slug>/…` (normally `/mnt/dock/<slug>/…`). Mount `{{ media_volume_path }}` only if needed, read-only where possible. Check host directory ownership for the image's runtime UID.
3. For a stack using Alpina's IPv6 bridge convention, import `contrib/compose_helpers.j2` `with context` and use `helpers.default_network(index) | indent(2)` under `networks:`, as in `n8n`. Pick an unused `/80` index after searching `default_network(` and explicit subnet definitions across apps **and** shared services. Index `0` is reserved for Docker's default bridge. Keep dependencies on the stack network and don't publish their ports.
4. For an HTTP route, use `helpers.traefik_labels('<host>', port='<internal-port>') | indent(6)` as the list item shown in `n8n`. Set the app's external URL to `https://<host>.{{ domain }}` where required and verify DNS points to the right Traefik instance in each intended environment. Don't publish a host port just for the HTTP route. For forward auth, use `auth=true` **and** add the matching host and allowed groups to [`apps-proxy.yaml.j2`](../../../roles/alpina/templates/services/authentik/blueprints/apps-proxy.yaml.j2), which also registers the provider with the embedded outpost. For native OIDC, use [`apps-oauth2.yaml.j2`](../../../roles/alpina/templates/services/authentik/blueprints/apps-oauth2.yaml.j2), match the app's exact callback and client configuration, and set the intended groups. Don't add forward auth to a native OIDC route by default.
5. Put shared variables in [`group_vars/alpina/vars.yml`](../../../group_vars/alpina/vars.yml) and environment-specific values in `inventories/{staging,prod}/group_vars/alpina/vars.yml`. Reference secrets as `vault_<slug>_…` variables backed by the matching encrypted `vault.yml` (shared or per inventory). Ask the operator to supply secrets using the existing `alpina` vault workflow; don't commit plaintext or log rendered values. Put container secrets in `.env.<service>.j2` and reference `.env.<service>` in Compose `env_file`. The deploy task renders these files as `0600` with diffs disabled; the same protection does not apply to other template names.
6. If the app needs manual setup or upgrade steps, document the URL, first-run steps, and backup/restore requirements in [`README.md`](../../../README.md). Call out required DNS, secret provisioning, and persistent paths in the handoff.

## Validate before rollout

- Run `poetry install` if dependencies aren't installed. Run an Ansible syntax check for each intended inventory (replace `staging` with `prod` for production):
  ```sh
  poetry run ansible-playbook --vault-id alpina@contrib/rbw-client.sh -i inventories/staging services.yml --syntax-check
  ```
  Use the operator's vault ID override if needed. Syntax checks don't render the app templates or check that their variables exist.
- When possible, render with representative non-secret inputs and run `docker compose config --quiet` from the rendered stack directory with its env files present. Don't pass a raw `.j2` file to Compose. Check that paths, labels, and container ports match the intended setup.
- Don't deploy as a validation shortcut. With explicit authorization, use `make services env=staging` first. This runs the full services playbook (all registered stacks, image pulls, orphan removal, and Docker pruning), not just the new app. After staging deployment, check `docker compose ps` from the deployed stack directory and verify the intended route and access policy, including denied access where applicable. Don't run against production without separate authorization. Report checks skipped and any remaining operator steps.
