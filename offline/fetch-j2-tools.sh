#!/usr/bin/env bash
# Terraform, provider vSphere et Pester, versions et empreintes figées. A exécuter en zone connectée.
# usage : offline/fetch-j2-tools.sh [dossier]   (défaut : build/j2-tools)
set -euo pipefail
umask 027

out="${1:-$(dirname "$(dirname "$(readlink -f "$0")")")/build/j2-tools}"
mkdir -p "$out"
out="$(readlink -f "$out")"
mirror="$out/terraform/mirror/registry.terraform.io/vmware/vsphere"
mkdir -p "$mirror" "$out/pester"

get() { # url destination sha256
  curl -fsSL --output "$2" "$1"
  echo "$3  $2" | sha256sum --strict --quiet -c -
}

get https://releases.hashicorp.com/terraform/1.17.3/terraform_1.17.3_linux_amd64.zip \
  "$out/terraform/terraform_1.17.3_linux_amd64.zip" \
  c020da3e2b9e6ab1484119034bfe4233aa2b1669fc10e2455edded020ccd0510
get https://github.com/vmware/terraform-provider-vsphere/releases/download/v2.17.1/terraform-provider-vsphere_2.17.1_linux_amd64.zip \
  "$mirror/terraform-provider-vsphere_2.17.1_linux_amd64.zip" \
  87a9d25d4a413fc52a01328ff34aea3865b2e22504a35b85b77a86712b3792ce
get https://api.nuget.org/v3-flatcontainer/pester/5.9.1/pester.5.9.1.nupkg \
  "$out/pester/pester.5.9.1.nupkg" \
  1b18c45f1187f8a7b7a4de66b3fe7333a97d78efd1519c26029558fff432273a

cat >"$out/terraform/offline.tfrc" <<TFRC
provider_installation {
  filesystem_mirror {
    path = "$out/terraform/mirror"
  }
}
TFRC
echo "Prêt : $out"
