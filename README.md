# matter-virtual-switch

A Matter bridge of on/off switches that exist only in the bridge. Home automations set and read them, for things like "guests are staying" or "away mode". Each switch keeps its state when the container restarts.

Every switch is bridged as a Matter on/off plug, so Apple Home, Google Home, Alexa and Home Assistant can all use it. It runs under [matter-manager](https://github.com/Crystal-Matter/matter-manager) or on its own with Docker Compose.

## Configuration

Copy `config.example.yaml` to `config.yaml` and list the switches.

```yaml
switch:
  - id: "guests"
    name: "Guests staying"
  - id: "away"
    name: "Away mode"
```

| Setting | Purpose |
| --- | --- |
| `id` | Identifies the switch to home apps. It is never shown. 1 to 32 lower case letters, digits, `_` or `-`, different for every switch. |
| `name` | Shown in home apps, at most 32 bytes. |

Restart the bridge after editing the config.

### Changing switches

- **Renaming.** Change `name` and keep `id`. Home apps see the same device, so it keeps its state, room and automations. An app that has its own name for the switch may keep showing that one.
- **Adding, removing and reordering.** The other switches aren't affected: each keeps its state and stays the same device in home apps.
- **Changing an `id`** makes a new switch that starts off, and home apps drop the old one with its automations. The same happens when a switch is removed and later added back.

### State

A switch starts off. Its state is written to `matter-data/` a quarter of a second after it changes, and read back when the bridge starts, so it survives a restart or an update of the container.

## Docker Compose

Run these commands on a Linux host on the same LAN as the Matter controller.

```sh
cp config.example.yaml config.yaml
docker compose pull
docker compose up -d
docker compose logs -f matter-virtual-switch
```

Compose mounts `./config.yaml` read-only and stores Matter state, including each switch's state, in `./matter-data/`. Host networking provides Matter UDP and multicast DNS.

Compose runs as UID and GID 1000 by default. To run as a different account, set `MATTER_UID` and `MATTER_GID` in `.env` to that account's `id -u` and `id -g`, and make sure it can read `config.yaml` and write to `matter-data/`. Set `MATTER_PORT` in `.env` when another bridge on the host already uses UDP port 5540.

Use the manual pairing code or QR payload printed on first start to add the bridge to your Matter controller. The bridge uses the Crystal Matter development attestation identity.

To build locally, uncomment `build: .` in `docker-compose.yml` and run `docker compose up -d --build`.

### Back up or move the bridge

Stop the bridge before backing up `matter-data/`. Copy that directory and `config.yaml` to the new host, then check ownership before starting Compose. Keep the backup private because it contains Matter pairing keys.

### Publish the Docker image

CI publishes the image after every push to `main` that passes the checks. It needs two settings in the GitHub repository, and skips publishing until the variable is set:

- a `DOCKERHUB_USERNAME` variable, the Docker Hub account that owns `stakach/matter-virtual-switch`
- a `DOCKERHUB_TOKEN` secret, a Docker Hub access token for that account with read and write access

To publish by hand, sign in to Docker Hub with access to `stakach/matter-virtual-switch`, then run the publish script.

```sh
docker login
./scripts/publish-image.sh
```

The script builds statically linked binaries for `linux/amd64` and `linux/arm64` and publishes both as `stakach/matter-virtual-switch:latest` with a scratch runtime. Bump the version in `shard.yml` for every image you publish.

## Run locally

Requires Crystal 1.22 or later and OpenSSL.

```sh
shards install
shards build matter-virtual-switch
bin/matter-virtual-switch
```

| Variable | Purpose | Default |
| --- | --- | --- |
| `VIRTUAL_SWITCH_CONFIG_FILE` | The configuration file | `config.yaml` |
| `MATTER_STORAGE_FILE` | The Matter state and each switch's state | `data/matter-virtual-switch.yml` |
| `MATTER_PORT` | The Matter UDP port | `5540` |
| `LOG_LEVEL` | `trace`, `debug`, `info`, `warn` or `error` | `info` |

## Development

```sh
crystal tool format
bin/ameba
crystal spec
```
