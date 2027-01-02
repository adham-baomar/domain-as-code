# Jalon J2 : forêt `lab.local`, DC, Tiering (vSphere 7)

**État : écrit, validé hors ligne (lint, `terraform validate`), pas encore exécuté sur le lab.** Tout s'exécute depuis `ANS01`.

## 1. Outils (Internet ouvert, voir J1 §1 et §3)

```bash
cd ~/domain-as-code && git pull --ff-only
offline/fetch-j2-tools.sh          # Terraform 1.17.3, provider 2.17.1, Pester 5.9.1 : empreintes figées
```

Refermer Internet, puis :

```bash
T=~/domain-as-code/build/j2-tools
unzip -o "$T/terraform/terraform_1.17.3_linux_amd64.zip" terraform -d ~/bin
export PATH="$HOME/bin:$PATH" TF_CLI_CONFIG_FILE="$T/terraform/offline.tfrc" CHECKPOINT_DISABLE=1
```

L'image Execution Environment est celle du bundle J1 (`podman images dac-ee`).

## 2. Secrets

Mots de passe distincts, 20 caractères minimum, complexes. Jamais dans un fichier du dépôt.

```bash
for v in DAC_BOOTSTRAP_PASSWORD DAC_DSRM_PASSWORD DAC_ADM_T0_PASSWORD DAC_ADM_T1_PASSWORD \
         DAC_ADM_T2_PASSWORD DAC_SVC_DEPLOY_T0_PASSWORD TF_VAR_vcenter_password; do
  read -rsp "$v: " "$v"; echo; export "$v"
done
export TF_VAR_admin_password="$DAC_BOOTSTRAP_PASSWORD"
```

Alternative : `ansible-vault create inventory/lab/group_vars/all/vault.yml` (variables `vault_dac_*`), après avoir déplacé `group_vars/all.yml` en `group_vars/all/main.yml`.

## 3. VM DC01 et DC02

```bash
cd ~/domain-as-code/provisioning/terraform
cp lab.example.tfvars lab.tfvars && nano lab.tfvars     # datastore : vérifier le nom réel
terraform init -input=false -lockfile=readonly
terraform plan -var-file=lab.tfvars -out=dc.tfplan      # attendu : 2 à créer, 0 à détruire
terraform apply dc.tfplan && rm dc.tfplan
```

`terraform.tfstate` contient le mot de passe en clair (EXC-07) : `chmod 600`, jamais copié hors d'`ANS01`.

**Si la personnalisation vSphere échoue** (non prouvée : WS2025 sur vSphere 7, template déjà généralisé) : supprimer les deux VM, `terraform apply -var customize=false`, puis à la console de chaque DC, après avoir saisi `TF_VAR_admin_password` comme mot de passe `Administrator` :

```powershell
$ip = '10.10.10.11'; $name = 'DC01'; $dns = '127.0.0.1'   # DC02 : .12, DC02, 10.10.10.11
New-NetIPAddress -InterfaceAlias (Get-NetAdapter).Name -IPAddress $ip -PrefixLength 24 -DefaultGateway 10.10.10.1
Set-DnsClientServerAddress -InterfaceAlias (Get-NetAdapter).Name -ServerAddresses $dns
Rename-Computer -NewName $name -Restart
# après redémarrage :
& C:\Windows\Setup\Scripts\Configure-WinRMHttps.ps1 -AllowedRemoteAddress 10.10.10.60
```

## 4. Épingler les certificats WinRM

Attendre la fin du premier démarrage (connexion automatique unique), puis :

```bash
cd ~/domain-as-code
provisioning/get-winrm-cert.sh DC01 10.10.10.11
provisioning/get-winrm-cert.sh DC02 10.10.10.12
```

Comparer chaque empreinte avec la console **avant** de répondre `o`.

## 5. Forêt, DC réplica, Tiering

```bash
EE=$(podman images --format '{{.Repository}}:{{.Tag}}' | grep '/dac-ee:' | head -1)
run() {
  podman run --rm -it --network host -w /repo \
    -v "$HOME/domain-as-code:/repo:Z" -v "$HOME/dac-certs:/certs:ro,Z" \
    -e DAC_CERT_DIR=/certs -e DAC_BOOTSTRAP_PASSWORD -e DAC_DSRM_PASSWORD \
    -e DAC_ADM_T0_PASSWORD -e DAC_ADM_T1_PASSWORD -e DAC_ADM_T2_PASSWORD -e DAC_SVC_DEPLOY_T0_PASSWORD \
    -e DAC_PESTER_NUPKG=/repo/build/j2-tools/pester/pester.5.9.1.nupkg \
    "$EE" ansible-playbook "$@"
}
run playbooks/10-ad.yml
run playbooks/10-ad.yml     # attendu : changed=0, failed=0
```

## 6. Tests Pester

```bash
run playbooks/11-ad-tests.yml
```

Rapport NUnitXml : `evidence-<date>/pester/ad-results.xml` (ignoré par Git).

## 7. Points de contrôle

| Symptôme | Action |
|---|---|
| Échec masqué par `no_log` à la promotion | Console du DC : `C:\Windows\debug\dcpromo.log` |
| Après redémarrage, profil réseau non `DomainAuthenticated` (défaut connu de certaines builds WS2025) | `Restart-NetAdapter *`, puis installer la LCU |
| Réplication en échec juste après la promotion | Attendre 15 minutes, `repadmin /replsummary`, relancer les tests |
