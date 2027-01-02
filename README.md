# Domain-as-Code : Active Directory & PKI sous Windows Server 2025

Déploiement, durcissement, test et audit d'un socle AD DS + AD CS à partir de Git, en environnement **air-gapped**. Toutes les données sont fictives (`lab.local`, `10.10.x.0/24`).

Architecture : [`docs/DAT.md`](docs/DAT.md).

> **État : J0 et J1 validés sur le lab (2027-01-02).** J2 écrit, à exécuter sur le lab.

## Jalons

| Jalon | Contenu | Terminé quand | État |
|---|---|---|---|
| J0 | Socle réseau et cloisonnement vSphere ([guide](docs/J0-RESEAU.md)) | Tests d'étanchéité sans échec | Validé (lab) |
| J1 | Bundle offline, image WS2025, WinRM HTTPS | VM reconstruite sans Internet | Validé (lab) |
| J2 | Forêt, DC, OU, comptes ([guide](docs/J2-AD.md)) | `changed=0` au second passage | À valider |
| J3 | PKI 2 niveaux, OCSP | Chaîne et révocation prouvées | À faire |
| J4 | GPO, FAST, silos | Refus inter-tiers démontrés | À faire |
| J5 | Rempart, preuves | Une régression injectée fait échouer le pipeline | À faire |

## Arborescence

```text
.github/workflows/lint.yml       yamllint + ansible-lint
network/                         Pare-feu VyOS et tests d'étanchéité (J0)
offline/                         Execution Environment et bundle air-gapped
provisioning/packer/             Gabarit vSphere, réponses d'installation, WinRM HTTPS
provisioning/terraform/          VM DC01 et DC02 (J2)
roles/, playbooks/, inventory/   Forêt AD et Tiering (J2)
tests/pester/ad/                 Tests Pester v5 (J2)
docs/DAT.md                      Dossier d'architecture
```

## Construire le bundle (zone connectée)

Prérequis : Linux x86_64, `podman` (ou `docker`), Python >= 3.12, `packer`, `curl`.

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install ansible-builder==3.2.0 ansible-core==2.21.7
BUNDLE_SIGNING_KEY=<id-clé-gpg> offline/build-bundle.sh
```

Sortie dans `build/bundle-<date>-<commit>/` : image EE (`ee/`), wheels (`wheels/`), collections (`collections/`), Packer et son plugin vSphere (`packer/`), `manifest.sha256` et sa signature.

### Vérifier en zone isolée

La clé publique doit avoir été importée par un canal distinct.

```bash
gpg --verify manifest.sha256.asc manifest.sha256
sha256sum --strict -c manifest.sha256
# Aucun fichier hors manifeste (la commande ne doit rien afficher)
comm -13 <(sed 's/^[0-9a-f]*  //' manifest.sha256 | sort) \
         <(find . -type f ! -name 'manifest.sha256*' | sort)
```

## Image Windows Server 2025

### Construire l'image sur vSphere (zone isolée)

Séquence complète depuis ANS01 : [`docs/J1-IMAGE.md`](docs/J1-IMAGE.md).

Prérequis : vSphere 7 (jalon [J0](docs/J0-RESEAU.md) ; sur vSphere 8, passer `guest_os_type = "windows2022srvNext_64Guest"`), ISO WS2025 dans un datastore, DHCP sur le réseau de build, certificat vCenter approuvé par la machine Packer, `xorriso`, compte vCenter autorisé à créer des VM et à téléverser dans le datastore.

```bash
unzip packer/packer_*_linux_amd64.zip -d ~/bin          # depuis le bundle vérifié
export PACKER_PLUGIN_PATH="$PWD/packer/plugins" CHECKPOINT_DISABLE=1
cd <dépôt>/provisioning/packer
cp ws2025.example.pkrvars.hcl ws2025.pkrvars.hcl        # puis adapter
read -rsp 'vCenter: ' PKR_VAR_vcenter_password; echo
read -rsp 'Administrator temporaire: ' PKR_VAR_admin_password; echo
export PKR_VAR_vcenter_password PKR_VAR_admin_password
packer validate -var-file=ws2025.pkrvars.hcl .
packer build -var-file=ws2025.pkrvars.hcl .
```

Réussite : le build se termine, affiche les deux règles `DAC-WinRM-*` et le certificat public. Le build généralise la VM (`sysprep`) et la convertit en template.

### Fichier de réponses

`provisioning/packer/unattend.xml` est un gabarit pour la fonction Packer `templatefile`. Variables :

| Variable | Rôle |
|---|---|
| `admin_password` | Mot de passe temporaire, fourni au build, jamais versionné |
| `image_name` | Nom de l'image dans `install.wim` (ex. `Windows Server 2025 SERVERSTANDARDCORE`) |
| `product_key` | Clé d'installation publique (GVLK) ; chaîne vide pour un média d'évaluation |
| `winrm_allowed_remote` | Sources autorisées sur 5986 (ex. `10.10.10.60`) |

Le script `Configure-WinRMHttps.ps1` doit être placé à la racine du CD de réponses.

### Points d'attention

- Le compte temporaire est l'`Administrator` intégré. Son mot de passe doit être changé après la jonction au domaine (J2).
- Hors domaine, Kerberos est impossible : l'amorçage utilise NTLM (`Negotiate`) dans TLS.
- Le certificat est auto-signé et valable 30 jours. Côté Ansible, l'épingler (`ansible_psrp_ca_cert`), sans jamais ignorer la validation.
- L'empreinte affichée dans la console de la VM sert à vérifier le certificat exporté avant de lui faire confiance.
- Avec Packer : `winrm_use_ssl = true`, `winrm_use_ntlm = true` (Basic est désactivé).

## Hygiène

Aucun secret, clé privée, état Terraform, binaire, archive ni export réel dans ce dépôt (voir `.gitignore` et DAT §5).
