# Jalon J1 : bundle offline et image Windows Server 2025 (vSphere 7)

**État : build réussi sur le lab le 2027-01-02. La généralisation (§6) reste à tester.** Tout s'exécute depuis `ANS01` (`10.10.10.60`), sauf la bascule Internet (console de `FW-DAC01`). Remplacer les `<...>` ; ne jamais les versionner.

## 1. Ouvrir Internet (FW-DAC01)

Cocher **Connected** sur la 6ᵉ carte de `FW-DAC01`, puis (le script `vyos-internet.sh` échoue sur VyOS Rolling, bascule manuelle sans `save` : un redémarrage referme) :

```text
configure
delete interfaces ethernet eth5 disable
delete nat source rule 900 disable
delete firewall ipv4 forward filter rule 890 disable
delete firewall ipv4 forward filter rule 910 disable
commit
exit
```

## 2. Prérequis et bundle (ANS01)

```bash
sudo apt update
sudo apt install -y git curl unzip gnupg xorriso podman python3-venv

PV=1.16.3; Z=packer_${PV}_linux_amd64.zip; U=https://releases.hashicorp.com/packer/$PV
mkdir -p ~/dl ~/bin && cd ~/dl
curl -fsSLO $U/$Z && curl -fsSLO $U/packer_${PV}_SHA256SUMS
grep " $Z\$" packer_${PV}_SHA256SUMS | sha256sum --strict -c - && unzip -o $Z packer -d ~/bin
export PATH="$HOME/bin:$PATH" CHECKPOINT_DISABLE=1

cd ~
[ -d domain-as-code ] || git clone https://github.com/adham-baomar/domain-as-code
cd domain-as-code && git switch main && git pull --ff-only

python3 -m venv .venv && . .venv/bin/activate
pip install ansible-builder==3.2.0 ansible-core==2.21.7
offline/build-bundle.sh        # BUNDLE_SIGNING_KEY=<id> pour signer le manifeste
deactivate
```

Le plugin vSphere `2.5.1` est téléchargé dans le bundle par `packer init` (binaire officiel, aucune recompilation).

## 3. Refermer Internet

```text
configure
set interfaces ethernet eth5 disable
set nat source rule 900 disable
set firewall ipv4 forward filter rule 890 disable
set firewall ipv4 forward filter rule 910 disable
commit
exit
```

Décocher la 6ᵉ carte. Contrôle depuis ANS01 : `curl -m5 https://github.com` doit échouer.

## 4. Préparer le build (air-gapped)

### 4.1 Bundle

```bash
cd ~/domain-as-code
B=$(ls -d "$PWD"/build/bundle-* | tail -1)
(cd "$B" && sha256sum --strict --quiet -c manifest.sha256) && echo OK
export PATH="$HOME/bin:$PATH" CHECKPOINT_DISABLE=1 PACKER_PLUGIN_PATH="$B/packer/plugins"
packer version && packer plugins installed
```

### 4.2 AC du vCenter (une fois)

```bash
echo '<IP_VCENTER> <FQDN_VCENTER>' | sudo tee -a /etc/hosts   # si absent
curl -k -o /tmp/vc-ca.zip https://<FQDN_VCENTER>/certs/download.zip
unzip -o /tmp/vc-ca.zip -d /tmp/vc-ca
for f in /tmp/vc-ca/certs/lin/*.0; do openssl x509 -in "$f" -noout -subject -fingerprint -sha256; done
```

Comparer les empreintes avec celles relevées sur un poste qui fait déjà confiance au vCenter, puis :

```bash
for f in /tmp/vc-ca/certs/lin/*.0; do sudo cp "$f" "/usr/local/share/ca-certificates/vc-$(basename "$f").crt"; done
sudo update-ca-certificates
curl -sSI https://<FQDN_VCENTER>/ | head -1     # sans -k
```

### 4.3 Variables

```bash
cd ~/domain-as-code/provisioning/packer
cp ws2025.example.pkrvars.hcl ws2025.pkrvars.hcl
nano ws2025.pkrvars.hcl
```

## 5. Valider et construire

```bash
read -rsp 'Mot de passe vCenter: ' PKR_VAR_vcenter_password; echo
read -rsp 'Administrator temporaire (14+ car., complexe): ' PKR_VAR_admin_password; echo
export PKR_VAR_vcenter_password PKR_VAR_admin_password
packer validate -var-file=ws2025.pkrvars.hcl .
packer build -on-error=ask -var-file=ws2025.pkrvars.hcl .
unset PKR_VAR_vcenter_password PKR_VAR_admin_password
```

En cas d'échec : relancer avec `PACKER_LOG=1 PACKER_LOG_PATH=~/packer.log` et `-force` si la VM `tpl-ws2025` existe encore.

Réussite : le build se termine, affiche les deux règles `DAC-WinRM-*` et le certificat public, puis `sysprep` éteint la VM et elle devient le template `tpl-ws2025`.

Si `tpl-ws2025` existe déjà, `packer build -force` la **supprime** avant de reconstruire. En cas d'échec de `sysprep` : `C:\Windows\System32\Sysprep\Panther\setuperr.log` dans la VM.

## 6. Contrôler un clone

1. vCenter : clic droit sur `tpl-ws2025` > **New VM from This Template**, nom `test-clone`, dossier `Lab-Domain-as-Code`, réseau `DAC-T0`, sans spécification de personnalisation.
2. Console : définir le mot de passe `Administrator` demandé au premier démarrage.
3. Dans le clone :

```powershell
hostname                                                  # nom aléatoire WIN-...
Get-Content $env:windir\Setup\Scripts\FirstBoot.log       # certificat créé, aucune erreur
Get-ChildItem Cert:\LocalMachine\My | Format-List FriendlyName, NotBefore   # un seul, daté du clone
winrm enumerate winrm/config/listener                     # HTTPS seul
(New-Object System.Security.Cryptography.X509Certificates.X509Certificate2 "$env:ProgramData\dac\winrm.pem").Thumbprint  # identique au listener
```

4. Supprimer `test-clone`.

Le template conserve le certificat du build (sa clé ne survit pas au `sysprep`) et le mot de passe temporaire jusqu'au premier démarrage d'un clone : limiter qui peut le lire ou le cloner. Si l'IP du clone change, relancer `Configure-WinRMHttps.ps1 -AllowedRemoteAddress 10.10.10.60`.
