# Jalon J0 : socle réseau et cloisonnement (vSphere 7)

**État : validé sur le lab le 2027-01-02** avec `dac_probe.py` (rôles `mgmt`, `t1`, `t2`, `ans01` : 88 cas, 0 échec). Le rôle `paw-t0` reste à jouer quand la PAW ou son clone existera.

**Carte de gestion de FW-DAC01 :** la 5ᵉ carte va sur le port group `Management` de `DSwitch_MGMT`, commun aux ESXi, et non sur `VM Network` (`vSwitch0`, local à un hôte).

> vSphere 7 est hors support général depuis le [2 octobre 2025](https://knowledge.broadcom.com/external/article/415405/end-of-general-support-for-vsphere-70.html). L'identifiant d'OS invité « Windows Server 2025 » n'existe [qu'à partir de l'API 8.0.0.1](https://developer.broadcom.com/xapis/vsphere-web-services-api/latest/vim.vm.GuestOsDescriptor.GuestOsIdentifier.html) : le gabarit Packer utilise `windows2019srvNext_64Guest`. Support de WS2025 sur ESXi 7 à contrôler dans le Broadcom Compatibility Guide.

## 1. Marqueurs à relever (ne jamais les versionner)

| Marqueur | Valeur |
|---|---|
| `<IP_VCENTER>` / `<FQDN_VCENTER>` | vCenter_core |
| `<IP_FW_MGMT>` / `<PREFIXE_MGMT>` | Adresse libre pour FW-DAC01 sur `DSwitch_MGMT / Management` |
| `<GW_MGMT>` | Passerelle du réseau `Management` (seulement si vCenter est dans un autre sous-réseau) |
| `<IP_DNS_AMONT>` | Résolveur accessible depuis `DSwitch_INTERNET` |
| `<PG_INTERNET>` | Port group de sortie sur `DSwitch_INTERNET` |

## 2. vCenter

### 2.1 Prérequis
- Les **2 ESXi** sont membres de `DSwitch_INFRA`, `DSwitch_PROD`, `DSwitch_USERS`, `DSwitch_MGMT`, `DSwitch_INTERNET` (Networking > VDS > Hosts).
- Les VLAN **110, 120, 130, 140** sont autorisés sur les trunks physiques des uplinks de ces VDS. Sinon, deux VM sur des hôtes différents ne se voient pas.
- Le réseau `Management` de `DSwitch_MGMT` atteint `<IP_VCENTER>:443` (même réseau, ou routé via `<GW_MGMT>`).
- Aucun de ces VLAN n'est déjà utilisé ou routé par le réseau physique (pas de SVI).

### 2.2 Dossier
Menu > **VMs and Templates** > clic droit sur le datacenter > New Folder > New VM and Template Folder > `Lab-Domain-as-Code`.

### 2.3 Port groups
Menu > **Networking** > clic droit sur le VDS > Distributed Port Group > New Distributed Port Group.

| Port group | VDS | VLAN type / ID |
|---|---|---|
| `DAC-T0` | `DSwitch_INFRA` | VLAN / 110 |
| `DAC-T1` | `DSwitch_PROD` | VLAN / 120 |
| `DAC-T2` | `DSwitch_USERS` | VLAN / 130 |
| `DAC-MGMT` | `DSwitch_MGMT` | VLAN / 140 |

Pour chacun : Port binding `Static`, Port allocation `Elastic`, puis Security : Promiscuous mode, MAC address changes, Forged transmits = **Reject**.

Équivalent PowerCLI :

```powershell
$pg = @{ 'DAC-T0' = 'DSwitch_INFRA', 110; 'DAC-T1' = 'DSwitch_PROD', 120
         'DAC-T2' = 'DSwitch_USERS', 130; 'DAC-MGMT' = 'DSwitch_MGMT', 140 }
foreach ($n in $pg.Keys) {
    New-VDPortgroup -VDSwitch (Get-VDSwitch -Name $pg[$n][0]) -Name $n -VlanId $pg[$n][1]
}
Get-VDPortgroup -Name 'DAC-*' | Get-VDSecurityPolicy
```

## 3. Création des VM (dossier `Lab-Domain-as-Code`)

### 3.1 FW-DAC01

| Paramètre | Valeur |
|---|---|
| OS invité | Linux > Debian GNU/Linux 11 (64-bit) ou plus récent proposé |
| vCPU / RAM / disque | 1 / 1 Go / 8 Go thin (passer à 2 Go si l'installation manque de mémoire) |
| Firmware | BIOS (Secure Boot désactivé) |
| SCSI / NIC | VMware Paravirtual / 6 × VMXNET3 |
| CD | ISO VyOS Rolling (noter la version exacte) |

Cartes, dans cet ordre : 1 `DAC-T0`, 2 `DAC-T1`, 3 `DAC-T2`, 4 `DAC-MGMT`, 5 `Management` (`DSwitch_MGMT`), 6 `<PG_INTERNET>` (**Connect at power on décoché**). Noter la MAC de chaque carte.

Démarrer, se connecter (`vyos` / `vyos`), lancer `install image`, choisir un mot de passe fort, éjecter l'ISO, redémarrer.

Contrôler la correspondance MAC / interface : au-delà de 4 cartes, l'ordre peut différer.

```text
show interfaces ethernet detail
```

En cas d'écart, corriger le `hw-id` avant d'appliquer la configuration (`set interfaces ethernet eth<N> hw-id <MAC>`), puis `commit`, `save`, `reboot`.

### 3.2 ANS01

| Paramètre | Valeur |
|---|---|
| OS invité | Ubuntu Linux (64-bit) |
| vCPU / RAM / disque | 2 / 4 Go / 60 Go thin |
| Firmware / NIC | EFI / VMXNET3 sur `DAC-T0` |
| CD | ISO Ubuntu Server 24.04 LTS |

Installation hors ligne : OpenSSH activé, aucun snap, réseau statique :

| Champ | Valeur |
|---|---|
| Subnet / Address | `10.10.10.0/24` / `10.10.10.60` |
| Gateway / Name server | `10.10.10.1` / `<IP_DNS_AMONT>` |

Après installation :

```bash
echo '<IP_VCENTER> <FQDN_VCENTER>' | sudo tee -a /etc/hosts
```

## 4. Configuration de FW-DAC01

### 4.1 Amorçage (console), accès SSH temporaire par `Management`

```text
configure
set interfaces ethernet eth4 address '<IP_FW_MGMT>/<PREFIXE_MGMT>'
set service ssh port '22'
commit
exit
```

### 4.2 Préparation et copie (poste d'administration joignant le réseau `Management`)

Travailler sur une copie hors du dépôt :

```bash
mkdir -p ~/dac-prive
sed -e 's|<IP_FW_MGMT>|x.x.x.x|g' -e 's|<PREFIXE_MGMT>|24|g' \
    -e 's|<IP_VCENTER>|x.x.x.x|g' -e 's|<IP_DNS_AMONT>|x.x.x.x|g' \
    network/vyos-fw-dac01.cfg > ~/dac-prive/fw.cfg
grep -nE "^set .*<" ~/dac-prive/fw.cfg    # doit ne rien afficher
scp ~/dac-prive/fw.cfg network/vyos-internet.sh vyos@<IP_FW_MGMT>:/home/vyos/
```

### 4.3 Application (console VyOS)

```text
sudo install -m 0755 /home/vyos/vyos-internet.sh /config/scripts/vyos-internet.sh
configure
source /home/vyos/fw.cfg
compare
commit-confirm 5
confirm
save
exit
```

Toute erreur affichée pendant `source` : `exit discard`, corriger, recommencer. Sans `confirm`, VyOS annule la configuration au bout de 5 minutes (redémarrage possible). Après `commit`, SSH n'est accepté que depuis `10.10.10.60`.

Si l'écriture de `CR/LF` par le poste Windows provoque des erreurs : `sed -i 's/\r$//'` sur les deux fichiers.

### 4.4 Sortie Internet temporaire

| Action | Commande (VyOS) |
|---|---|
| Ouvrir (ANS01 seul : DNS amont, HTTP, HTTPS) | `/config/scripts/vyos-internet.sh on` |
| Air-gapped | `/config/scripts/vyos-internet.sh off` |

Avant `on` : cocher **Connected** sur la 6ᵉ carte. Après `off` : la décocher (air-gapped strict).

## 5. Validation d'étanchéité

### 5.1 Ce que J0 peut prouver

| Flux | Chemin | Preuve au J0 |
|---|---|---|
| F2 | ANS01 → vCenter | Réelle (§5.2) |
| F5, F6, F7, F9, F10 | T1/T2 → T0 | Règles de pare-feu, serveurs simulés (§5.3) |
| F1, F3, F4, F8, F11 | Internes à `DAC-T0` | **Non testable au J0** : ne traversent pas FW-DAC01. Pare-feu Windows et tests Pester (J2 à J4) |

### 5.2 F2 et sortie Internet, depuis ANS01

```bash
ping -c2 10.10.10.1
curl -sSI --max-time 5 https://<FQDN_VCENTER>/ | head -1   # réponse HTTP (ajouter -k tant que l'AC vCenter n'est pas importée)
nc -vz -w5 <IP_VCENTER> 22                                 # délai dépassé
curl -m5 https://archive.ubuntu.com                        # après "off" : échec
```

### 5.3 Matrice inter-VLAN

Montage temporaire : sur ANS01, cloner le dépôt (`vyos-internet.sh on`, `git clone`, puis `off`), puis cloner la VM ANS01 en `TEST01` (à supprimer après la validation).

**Sur ANS01**, simuler DC, SubCA et PKI :

```bash
IF=$(ip -o -4 addr show | awk '/10\.10\.10\.60\//{print $2}')
for a in 11 21 22; do sudo ip addr add 10.10.10.$a/24 dev "$IF"; done
sudo python3 network/tests/dac_probe.py serve 10.10.10.11 10.10.10.21 10.10.10.22
```

**Sur TEST01** (console), changer de port group et d'adresse pour chaque rôle (`/etc/netplan/*.yaml`, puis `sudo netplan apply`) :

| Rôle | Port group | Adresse / passerelle | Commande |
|---|---|---|---|
| `t1` | `DAC-T1` | `10.10.20.50/24` / `10.10.20.1` | `python3 network/tests/dac_probe.py probe t1` |
| `t2` | `DAC-T2` | `10.10.30.101/24` / `10.10.30.1` | `python3 network/tests/dac_probe.py probe t2` |
| `mgmt` | `DAC-MGMT` | `10.10.40.200/24` / `10.10.40.1` | `python3 network/tests/dac_probe.py probe mgmt` |

**Sens T0 → autres zones.** Arrêter `serve` sur ANS01, retirer les adresses (`ip addr del`). TEST01 reste en `DAC-MGMT` :

```bash
# TEST01
sudo python3 network/tests/dac_probe.py serve 10.10.40.200
# ANS01
python3 network/tests/dac_probe.py probe ans01
```

Le rôle `paw-t0` demande un second clone (`10.10.10.50` en `DAC-T0`) pendant que TEST01 écoute en `DAC-MGMT`.

Réussite : `0 échec` pour chaque rôle. `jete` = bloqué ; `refused` ou `erreur` = le paquet n'a pas été bloqué, ou le montage est incomplet.

### 5.4 Ancien labo et réseau `Management`

Un ancien labo éteint ne répond pas : un délai dépassé vers ses adresses ne prouve rien. Prouver le cloisonnement ainsi :

```bash
# ANS01 : un hôte ALLUMÉ du réseau Management (ex. un ESXi) doit être inaccessible
python3 network/tests/dac_probe.py probe ans01 --extra-deny <IP_ESXI>:443
```

(les cas `MGMT_HOTE` exigent que TEST01 écoute encore)

```powershell
# vCenter : aucune VM du lab sur DSwitch_TEST
Get-VM -Location (Get-Folder 'Lab-Domain-as-Code') | Get-NetworkAdapter | Select-Object Parent, Name, NetworkName
```

```text
# VyOS : refus journalisés et compteurs
show firewall ipv4 forward filter
show log firewall
show ip route
```

### 5.5 Preuves à conserver (hors dépôt public)
Sorties de `dac_probe.py`, `show configuration commands` (expurgé), `show version`, liste des cartes réseau.

## 6. Retour arrière
Éteindre et supprimer les VM du dossier, puis supprimer les 4 port groups `DAC-*`. Aucun objet existant (VDS, `Management`, `VM Network`, ancien labo) n'est modifié.

## 7. Suite : J1
Sur ANS01 : Packer avec `network = "DAC-T0"`, `folder = "Lab-Domain-as-Code"` (DHCP `.200` à `.220` fourni par FW-DAC01).
