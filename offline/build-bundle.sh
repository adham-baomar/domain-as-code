#!/usr/bin/env bash
# Construit le bundle air-gapped : image EE, wheels Python, collections, manifeste SHA-256.
# A exécuter en zone connectée. Voir README.md.
set -euo pipefail
umask 027

OFFLINE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$OFFLINE_DIR")"

die() { printf 'ERREUR: %s\n' "$*" >&2; exit 1; }
log() { printf '==> %s\n' "$*"; }

RUNTIME="${CONTAINER_RUNTIME:-}"
if [[ -z "$RUNTIME" ]]; then
  if command -v podman >/dev/null; then RUNTIME=podman; else RUNTIME=docker; fi
fi
for cmd in "$RUNTIME" ansible-builder ansible-galaxy sha256sum git packer curl; do
  command -v "$cmd" >/dev/null || die "commande absente: $cmd"
done
[[ -z "${BUNDLE_SIGNING_KEY:-}" ]] || command -v gpg >/dev/null || die "gpg absent"

COMMIT="$(git -C "$REPO_DIR" rev-parse --short=12 HEAD 2>/dev/null || echo nogit)"
VERSION="$(date -u +%Y%m%d)-${COMMIT}"
OUT="${BUNDLE_DIR:-$REPO_DIR/build}/bundle-${VERSION}"
IMAGE="localhost/dac-ee:${VERSION}"
BASE_IMAGE="$(awk '/base_image:/{f=1} f && $1=="name:"{print $2; exit}' "$OFFLINE_DIR/execution-environment.yml")"
[[ "$BASE_IMAGE" == *@sha256:* ]] || die "image de base non épinglée par digest"

[[ ! -e "$OUT" ]] || die "le répertoire existe déjà: $OUT"
mkdir -p "$OUT"/{ee,wheels,collections,definition,packer/plugins}
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

log "Construction de l'Execution Environment"
ansible-builder build \
  --file "$OFFLINE_DIR/execution-environment.yml" \
  --context "$WORK/context" \
  --container-runtime "$RUNTIME" \
  --tag "$IMAGE" \
  --verbosity 2

log "Export de l'image"
"$RUNTIME" save --output "$OUT/ee/dac-ee-${VERSION}.tar" "$IMAGE"

log "Wheels Python (construits dans l'image de base, même ABI que l'EE)"
"$RUNTIME" run --rm \
  --volume "$OFFLINE_DIR/requirements.txt:/src/requirements.txt:ro,Z" \
  --volume "$OUT/wheels:/wheels:Z" \
  "$BASE_IMAGE" bash -euc '
    dnf install -y -q python3.12 python3.12-pip python3.12-devel gcc krb5-devel
    python3.12 -m pip wheel --no-cache-dir --wheel-dir /wheels -r /src/requirements.txt
  '

log "Collections Ansible"
ansible-galaxy collection download \
  --requirements-file "$OFFLINE_DIR/requirements.yml" \
  --download-path "$OUT/collections"

log "Packer et plugin vSphere"
PACKER_VERSION=1.16.3
PACKER_ZIP="packer_${PACKER_VERSION}_linux_amd64.zip"
PACKER_URL="https://releases.hashicorp.com/packer/${PACKER_VERSION}"
curl -fsSL --output "$OUT/packer/$PACKER_ZIP" "$PACKER_URL/$PACKER_ZIP"
curl -fsSL --output "$WORK/SHA256SUMS" "$PACKER_URL/packer_${PACKER_VERSION}_SHA256SUMS"
(cd "$OUT/packer" && grep " ${PACKER_ZIP}\$" "$WORK/SHA256SUMS" | sha256sum --strict --quiet -c -)
PACKER_PLUGIN_PATH="$OUT/packer/plugins" packer init "$REPO_DIR/provisioning/packer/ws2025.pkr.hcl"

cp "$OFFLINE_DIR"/{execution-environment.yml,requirements.yml,requirements.txt,bindep.txt} "$OUT/definition/"
"$RUNTIME" image inspect --format '{{.Id}}' "$IMAGE" > "$OUT/ee/image-id.txt"
printf 'commit=%s\nbase_image=%s\nimage=%s\n' "$COMMIT" "$BASE_IMAGE" "$IMAGE" > "$OUT/bundle.env"

log "Terraform, provider vSphere, Pester"
"$OFFLINE_DIR/fetch-j2-tools.sh" "$OUT"

log "Manifeste SHA-256"
(
  cd "$OUT"
  find . -type f ! -name 'manifest.sha256*' -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > manifest.sha256
  sha256sum --strict --quiet -c manifest.sha256
)

if [[ -n "${BUNDLE_SIGNING_KEY:-}" ]]; then
  gpg --batch --local-user "$BUNDLE_SIGNING_KEY" --armor --detach-sign \
    --output "$OUT/manifest.sha256.asc" "$OUT/manifest.sha256"
else
  log "ATTENTION: manifeste non signé (BUNDLE_SIGNING_KEY vide). Refusé par la règle de transfert du DAT."
fi

log "Bundle prêt: $OUT"
