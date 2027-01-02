# Dossier d'Architecture Technique : Domain-as-Code AD / PKI

| Champ | Valeur |
|---|---|
| Version | 0.4 (conception) |
| Date | 2027-01-01 |
| Statut | Architecture cible. Seul le cloisonnement réseau J0 est validé sur le lab (serveurs simulés). |
| Domaine de référence | `lab.local` (données fictives) |

Marqueur **[À VALIDER]** : hypothèse à démontrer avant d'être considérée comme acquise (liste au §6).

## 1. Contexte et objectifs

Déployer, durcir, tester et auditer en continu un socle **Active Directory + PKI AD CS** sous **Windows Server 2025**, en environnement **air-gapped**, à partir d'un dépôt Git (*Domain-as-Code*).

| Objectif | Critère d'acceptation |
|---|---|
| Reproductibilité | Environnement reconstruit de zéro sans accès Internet |
| Idempotence | Second passage Ansible avec `changed=0` et `failed=0` |
| Conformité fonctionnelle | 0 échec **Pester v5**, tests positifs et tests de refus |
| Non-régression sécurité | **Rempart v4.0.0** `diff --fail-on-regression` sans régression |
| Traçabilité | Archive de preuves signée, liée à un commit et à un bundle |

**Périmètre :** forêt mono-domaine, 2 DC, PKI à 2 niveaux, OCSP, Tiering T0/T1/T2, PAW-T0, GPO de durcissement, silos d'authentification.
**Hors périmètre :** serveurs métier, SIEM, HSM, déploiement de vSphere lui-même.

| Composant | Rôle |
|---|---|
| Ansible (`ansible.windows`, `microsoft.ad`) en Execution Environment | Configuration |
| Packer + Terraform (provider vSphere) | Images et VM |
| Pester v5 | Tests post-déploiement |
| Rempart v4.0.0 (binaire fourni, hors dépôt) | Audit et comparaison à une baseline |

## 2. Architecture logique et cloisonnement

### 2.1 Zones

```mermaid
flowchart LR
  subgraph ZC["Zone connectée (build)"]
    SRC["Sources : ISO WS2025 + LCU,<br/>images de base, collections,<br/>modules PowerShell, Rempart"]
    BUILD["Poste de build<br/>ansible-builder, Packer plugins,<br/>providers Terraform"]
    MAN["Bundle + manifeste SHA-256<br/>+ signature détachée"]
    SRC --> BUILD --> MAN
  end

  subgraph SAS["SAS de transfert contrôlé"]
    SCAN["Analyse antimalware<br/>Vérification signature et empreintes<br/>Journal d'import"]
  end

  subgraph ZI["Zone isolée"]
    REPO["Dépôt Git interne<br/>et dépôt d'artefacts"]
    CTL["Contrôleur Ansible Linux (T0)"]
    VC["vCenter / ESXi (T0)"]
    VMS["VM Windows Server 2025"]
    ROOT["Root CA hors ligne<br/>(aucune carte réseau)"]
    REPO --> CTL
    CTL -->|API 443| VC
    VC --> VMS
    CTL -->|WinRM 5986| VMS
  end

  MAN -->|média à sens unique| SCAN -->|média dédié| REPO
  VMS -.->|"cérémonie manuelle (média)"| ROOT
```

**Règles de transfert**

- La signature du manifeste est vérifiée avec une clé publique déposée en zone isolée par un canal distinct. Une empreinte seule ne prouve pas l'origine.
- Tout fichier absent du manifeste, ou dont l'empreinte diffère, entraîne le rejet du bundle complet.
- Aucun retour de données vers la zone connectée. Les preuves restent en zone isolée.
- La clé privée de signature des bundles ne quitte pas la zone connectée.

**Contenu du bundle :** image Execution Environment exportée (`ansible-builder` puis `podman save`), collections aux versions figées, plugins Packer et providers Terraform en miroir local, Pester v5, Rempart v4.0.0, ISO et mises à jour cumulatives.

### 2.2 Tiering

```mermaid
flowchart TB
  subgraph T0["Tier 0 : contrôle de l'identité"]
    PAW["PAW-T0"]
    DC["DC01 / DC02<br/>WS2025"]
    SUB["SUBCA01<br/>AC émettrice d'entreprise"]
    PKI["PKI01<br/>CDP/AIA HTTP + OCSP"]
    CTL["ANS01<br/>contrôleur Ansible"]
    VC["vCenter / ESXi"]
    ROOT["ROOTCA<br/>hors ligne"]
  end
  subgraph T1["Tier 1 : serveurs"]
    SRV["PAW-T1, serveurs membres"]
  end
  subgraph T2["Tier 2 : postes"]
    WS["Postes utilisateurs"]
  end

  PAW --> DC
  PAW --> SUB
  PAW --> PKI
  ROOT -.->|signe| SUB
  SRV -->|Kerberos, LDAPS, CRL, OCSP| T0
  WS -->|Kerberos, LDAPS, CRL, OCSP| T0
  T0 -. "aucune ouverture de session T0 sur T1/T2" .-x T1
```

| VM | Tier | Rôle | Adresse |
|---|---|---|---|
| DC01 | T0 | DC, rôles FSMO, source de temps | `10.10.10.11` |
| DC02 | T0 | DC | `10.10.10.12` |
| SUBCA01 | T0 | AC émettrice | `10.10.10.21` |
| PKI01 | T0 | CDP/AIA, répondeur OCSP (`pki.lab.local`) | `10.10.10.22` |
| PAW-T0 | T0 | Administration T0 | `10.10.10.50` |
| ANS01 | T0 | Contrôleur Ansible (Linux) | `10.10.10.60` |
| ROOTCA | T0 | AC racine, hors réseau | aucune |
| PAW-T1 | T1 | Administration T1 | `10.10.20.50` |
| WS01 | T2 | Poste utilisateur | `10.10.30.101` |
| vCenter | T0 | Gestion de l'hyperviseur (hors DAC, `VM Network`) | `<IP_VCENTER>` |

| Réseau | Usage |
|---|---|
| `10.10.10.0/24` | Serveurs et administration T0 |
| `10.10.20.0/24` | Tier 1 |
| `10.10.30.0/24` | Tier 2 |
| `10.10.40.0/24` | Gestion (réservé, vide au J0) |

Le Tiering est appliqué à deux niveaux : **identité** (silos, GPO de restriction d'ouverture de session) et **réseau** (VLAN, pare-feu).

## 3. Flux et authentification

### 3.1 Matrice des flux

Politique par défaut : refus. Tout flux absent de ce tableau est interdit.

| # | Source | Destination | Protocole / port | Usage |
|---|---|---|---|---|
| F1 | ANS01 | Serveurs Windows T0 | TCP 5986 | WinRM HTTPS, Kerberos |
| F2 | ANS01 | vCenter | TCP 443 | Provisionnement |
| F3 | ANS01 | DC | TCP/UDP 88, 464 ; 53 | Tickets Kerberos (armés FAST), DNS |
| F4 | PAW-T0 | Serveurs T0 | TCP 3389, 5986, 135 + RPC dynamiques | Administration |
| F5 | Membres T0/T1/T2 | DC | TCP/UDP 88, 464 | Kerberos, FAST inclus |
| F6 | Membres et applications | DC | TCP 636, 3269 | LDAPS, catalogue global |
| F7 | Membres | DC | TCP/UDP 53, UDP 123, TCP 445, TCP 135 + RPC dynamiques, TCP/UDP 389 | DNS, temps, SYSVOL, localisation et jonction |
| F8 | DC | DC | Flux de réplication AD DS | Réplication |
| F9 | Tous les membres | PKI01 | TCP 80 | CDP, AIA, OCSP |
| F10 | Membres autorisés à l'auto-inscription | SUBCA01 | TCP 135 + RPC dynamiques | Inscription de certificats |
| F11 | SUBCA01 | PKI01 | TCP 445 | Publication CRL et certificats d'AC |

- **HTTP pour CDP/AIA/OCSP** est volontaire : les objets sont signés, et HTTPS créerait une dépendance circulaire à la révocation.
- **Kerberos FAST** n'est pas un port distinct : c'est la protection des échanges AS/TGS sur le port 88.
- **LDAPS** : certificat émis par SUBCA01, TLS 1.2 minimum, signature LDAP exigée.

### 3.2 Pare-feu et matrice inter-VLAN

Deux niveaux de filtrage, **en refus par défaut**.

| Niveau | Choix | Rôle |
|---|---|---|
| Entre VLAN | **Stormshield SNS** (cible Défense), **VyOS** `FW-DAC01` (lab, `network/vyos-fw-dac01.cfg`) | Routage, filtrage à états entre tiers, journalisation des refus |
| Sur chaque serveur | **Pare-feu Windows Defender** par GPO | Refus entrant par défaut, y compris entre machines d'un même VLAN |

La [qualification ANSSI de Stormshield SNS](https://stormshield.com/news/stormshield-awarded-standard-qualification-for-its-stormshield-network-security-offering) porte sur des [versions précises](https://documentation.stormshield.eu/PLC/SNS/en/Content/SNS_Product_Life_Cycle/Policy_qualified_versions.htm), à vérifier à l'acquisition.

La matrice ci-dessous ne dépend d'aucun produit : elle se traduit à l'identique sur VyOS puis sur SNS. Seul le sens d'initiation est décrit ; les réponses sont admises par le suivi d'état.

| VLAN | Réseau | Zone |
|---|---|---|
| 110 (`DAC-T0`) | `10.10.10.0/24` | T0 |
| 120 (`DAC-T1`) | `10.10.20.0/24` | T1 |
| 130 (`DAC-T2`) | `10.10.30.0/24` | T2 |
| 140 (`DAC-MGMT`) | `10.10.40.0/24` | Gestion (réservé) |

Objets : `DCs` = `10.10.10.11`, `.12` ; `SUBCA` = `.21` ; `PKI` = `.22` ; `PAW-T0` = `.50` ; `ANS01` = `.60`. `RPC` = TCP 135 + 49152-65535.

| # | Source | Destination | Autorisé | Flux |
|---|---|---|---|---|
| N1 | `DAC-T1`, `DAC-T2` | DCs | TCP/UDP 53, 88, 389, 464 ; UDP 123 | F5, F7 |
| N2 | `DAC-T1`, `DAC-T2` | DCs | TCP 445, 636, 3269 ; RPC | F6, F7 |
| N3 | `DAC-T1`, `DAC-T2` | PKI | TCP 80 | F9 |
| N4 | `DAC-T1`, `DAC-T2` | SUBCA | RPC | F10 |
| N5 | ANS01, PAW-T0 | `DAC-MGMT` | TCP 443 | Administration (réservé) |
| N6 | PAW-T0 | `DAC-MGMT` | TCP 902 (console) | Administration |
| N7 | `DAC-MGMT` | DCs | TCP/UDP 53 ; UDP 123 | Nom et temps |
| F2 | ANS01 | `<IP_VCENTER>` (via `Management`) | TCP 443, NAT source | F2, build Packer |
| N8 | Tout | Tout | **Refus journalisé** | Défaut |

Aucun flux n'est initié de T0 vers T1 ou T2, ni entre T1 et T2. Les flux internes à un VLAN (F1, F3, F4, F8, F11) ne traversent pas le pare-feu réseau : ils relèvent du pare-feu Windows (GPO, jalon J4).

### 3.3 Authentification d'Ansible

| Phase | Mécanisme | Validation TLS |
|---|---|---|
| Amorçage (hors domaine) | Compte local temporaire sur WinRM HTTPS | Certificat auto-signé généré au provisionnement, **épinglé** (jamais `ignore`) |
| Après forêt, avant PKI | Kerberos | Certificat auto-signé épinglé |
| Régime nominal | Kerberos | Chaîne de l'AC interne |

CredSSP et Basic sont désactivés en régime nominal. Les tâches à double rebond utilisent `become`.

### 3.4 Silos et FAST

| Tier | Silo | Durée du TGT | Condition |
|---|---|---|---|
| T0 | `T0-Silo` | 120 min | Authentification uniquement depuis un appareil du silo T0 |
| T1 | `T1-Silo` | 120 min | Depuis un appareil du silo T1 |
| T2 | `T2-Silo` | 240 min | Depuis un appareil du silo T2 |

Les comptes d'administration sont membres de **Protected Users** et marqués non délégables. Les silos passent en mode audit, puis en application après preuves.

**Contrainte sur ANS01 :** avec la politique KDC « *Fail unarmored authentication requests* », une demande de TGT utilisateur non armée est rejetée, y compris pour un compte hors silo. La cible est donc :

1. ANS01 dispose d'un compte machine pré-créé en T0 (`MachineAccountQuota = 0`) et d'un keytab protégé (`root`, `0400`).
2. Le TGT du compte de déploiement est obtenu avec un ticket d'armure : `kinit -T <ccache_machine> svc-deploy-t0@LAB.LOCAL` (MIT Kerberos).
3. Ansible consomme ce cache de tickets. **[À VALIDER]** au jalon J1/J2, sur WS2025.

Repli si la preuve échoue : niveau KDC « *Always provide claims* », consigné comme exception supplémentaire avec sa compensation. Ce repli abaisse la protection de tout le domaine et demande une décision explicite.

### 3.5 Registre des exceptions assumées

#### EXC-04 : vCenter hors zones DAC et routeur à deux pieds

| Rubrique | Contenu |
|---|---|
| Écart | vCenter reste sur `VM Network`, non segmenté ; `FW-DAC01` relie le réseau de gestion (`DSwitch_MGMT / Management`) au lab |
| Justification | vCenter existant conservé sur son adresse |
| Risque | Le pare-feu du lab a une patte sur le réseau de gestion |
| Compensation | Seul F2 (ANS01 vers `<IP_VCENTER>:443`) est transmis ; SSH du pare-feu refusé côté `Management` ; aucune règle entrante |

#### EXC-05 : sortie Internet temporaire

| Rubrique | Contenu |
|---|---|
| Écart | ANS01 accède à Internet (DNS amont, HTTP, HTTPS) pendant l'approvisionnement |
| Compensation | Désactivée par défaut ; `vyos-internet.sh on\|off` ; carte vSphere déconnectée ensuite ; destinations privées refusées sauf le DNS amont |

#### EXC-06 : NTLM dans TLS pendant le J2

| Rubrique | Contenu |
|---|---|
| Écart | Ansible s'authentifie en `Administrator` intégré par Negotiate (NTLM depuis ANS01), pas en Kerberos |
| Justification | Avant la forêt, Kerberos est impossible ; l'armement FAST depuis ANS01 (V1) reste à prouver |
| Compensation | Certificat épinglé, 5986 limité à `10.10.10.60`, VLAN T0 |
| Fin | J4 : compte `svc-deploy-t0` en Kerberos, rotation puis désactivation de `Administrator` |

#### EXC-07 : mot de passe d'amorçage dans l'état Terraform

| Rubrique | Contenu |
|---|---|
| Écart | La personnalisation vSphere écrit le mot de passe `Administrator` dans `terraform.tfstate` |
| Risque | Après promotion, ce mot de passe est celui de l'`Administrator` du domaine |
| Compensation | État local sur ANS01, mode `0600`, ignoré par Git ; rotation du mot de passe au J4 |

#### EXC-01 : compte de déploiement hors silo T0

| Rubrique | Contenu |
|---|---|
| Écart | `svc-deploy-t0` n'est pas membre de `T0-Silo` |
| Justification | Un contrôleur Linux n'est pas un appareil de silo pris en charge. L'authentification composée depuis Linux n'est pas une configuration retenue |
| Risque | Compte à privilèges T0 sans restriction d'origine par le KDC |
| État par défaut | **Désactivé** |
| Activation | Manuelle, depuis PAW-T0, par un administrateur T0 distinct du compte activé ; ticket de maintenance ; expiration automatique (`accountExpires`) |
| Restrictions | Protected Users, AES uniquement, non délégable, ouverture de session interactive et RDP refusée, WinRM T0 accepté seulement depuis `10.10.10.60` et PAW-T0 |
| Privilèges | Domain Admins pendant la fenêtre ; Enterprise Admins ajouté seulement pour la création de forêt et l'installation de la PKI, puis retiré |
| Clôture | Désactivation, rotation du mot de passe, retrait des groupes, `kdestroy` |
| Audit | Événements 4722, 4725, 4724, 4728/4756, 4768, 4624 ; alerte sur toute utilisation hors fenêtre |
| Contrôle automatique | Test Pester : compte désactivé et absent des groupes privilégiés hors fenêtre |

```mermaid
sequenceDiagram
  actor Adm as Admin T0 (PAW-T0)
  participant AD as DC
  participant Ctl as ANS01
  participant Cib as Serveurs T0
  Adm->>AD: Active svc-deploy-t0 (expiration, groupes)
  Adm->>Ctl: Ouvre la fenêtre (secret saisi, non stocké)
  Ctl->>AD: AS-REQ armé FAST
  AD-->>Ctl: TGT
  Ctl->>Cib: WinRM HTTPS 5986 (Kerberos)
  Cib-->>Ctl: Résultats
  Ctl->>Ctl: kdestroy
  Adm->>AD: Désactive, retire les groupes, change le mot de passe
  Adm->>AD: Relève les événements de la fenêtre
```

#### EXC-02 : cérémonie manuelle de la Root CA

| Rubrique | Contenu |
|---|---|
| Écart | ROOTCA n'est ni pilotée par Ansible ni testée en ligne |
| Justification | La clé racine ne doit avoir aucun chemin réseau |
| Compensation | Scripts versionnés transportés sur média dédié, deux personnes, procès-verbal, empreintes consignées |
| Fréquence | Création, signature de SubCA, publication de CRL avant échéance (alerte à J-30), révocation |
| Preuves | `CAPolicy.inf`, CSR, certificat, CRL, empreintes SHA-256, sortie `certutil -verify -urlfetch` |

```mermaid
sequenceDiagram
  participant S as SUBCA01
  participant M as Média dédié
  participant R as ROOTCA hors ligne
  participant P as PKI01 / AD
  S->>M: CSR + empreinte
  M->>R: Vérification de l'empreinte (2 personnes)
  R->>R: Signature
  R->>M: Certificat SubCA + CRL racine
  M->>S: Installation du certificat
  M->>P: Publication HTTP et certutil -dspublish
  P-->>S: Contrôle de la chaîne et de la révocation
```

#### EXC-03 : certificat WinRM non vérifié pendant le build Packer

| Rubrique | Contenu |
|---|---|
| Écart | `winrm_insecure = true` pendant la construction de l'image |
| Justification | Le certificat auto-signé est créé pendant l'installation ; le communicateur Packer ne permet pas de l'épingler à l'avance |
| Risque | Interception sur le réseau de build, avec exposition d'une authentification NTLM du compte temporaire |
| Compensation | VLAN de build maîtrisé, 5986 limité à la seule machine Packer, mot de passe temporaire propre à chaque build |
| Limite | Ne s'applique pas à Ansible, qui épingle le certificat |

## 4. Idempotence, validation et preuves

### 4.1 Workflow

```mermaid
flowchart TB
  A["0. Import du bundle<br/>signature + SHA-256"] --> B["1. Provisionnement<br/>Packer, Terraform"]
  B --> C["2. Configuration Ansible<br/>OS, AD, PKI, GPO, silos"]
  R["Cérémonie Root CA"] -.-> C
  C --> D{"Second passage<br/>changed=0 ?"}
  D -- non --> X["Échec : corriger le code"]
  D -- oui --> E{"Pester v5<br/>0 échec ?"}
  E -- non --> X
  E -- oui --> F["Rempart<br/>collect, analyze"]
  F --> G{"diff --fail-on-regression<br/>0 régression ?"}
  G -- non --> X
  G -- oui --> H["Archive de preuves signée"]
```

### 4.2 Règles d'idempotence

- Modules déclaratifs en priorité (`microsoft.ad`, `ansible.windows`).
- AD CS, GPO et silos : pas de couverture complète par module. Les tâches `win_powershell` lisent l'état, comparent, puis positionnent `$Ansible.Changed`.
- Aucun `changed_when: false` pour masquer une écriture.
- Ordre imposé : OS, forêt, DC secondaire, OU et comptes, PKI, GPO, **silos en dernier**.
- Retour arrière : `Backup-GPO` avant import, snapshots hors DC, restauration de forêt testée à part (pas de retour par snapshot comme procédure de reprise des DC).

### 4.3 Tests Pester v5

| Suite | Exemples de contrôles | Exécution |
|---|---|---|
| `ad` | Réplication, FSMO, niveau fonctionnel 2025, DNS, temps | DC |
| `pki` | Chaîne, CDP/AIA joignables, OCSP `Good` et `Revoked`, LDAPS | Membre T0 |
| `tiering` | Silos appliqués, refus inter-tiers, état d'EXC-01 | PAW-T0, postes de test |
| `gpo` | Liaisons, paramètres effectifs (et non seulement la présence de la GPO) | Cibles |

Sortie NUnitXml. Un test de refus réussit seulement si le refus est constaté avec la bonne cause dans le journal.

### 4.4 Audit Rempart v4.0.0

Enchaînement : `collect`, `analyze`, puis `diff --fail-on-regression` contre une baseline approuvée. La syntaxe exacte et les codes de retour sont **[À VALIDER]** avec l'aide du binaire.

| Règle | Attendu | État |
|---|---|---|
| Création de dMSA (`msDS-DelegatedManagedServiceAccount`) sur les OU et conteneurs | Réservée au T0 | Couverte aussi par Pester |
| Écriture du lien `msDS-ManagedAccountPrecededByLink` et `msDS-DelegatedMSAState` | Réservée au T0, SACL active | Couverte aussi par Pester |
| Correctif CVE-2025-53779 sur les DC | Présent | Prérequis bloquant |
| `RMP-ACL-026`, `RMP-ACL-027` | Définition à confirmer dans Rempart | **[À VALIDER]** |

Le correctif CVE-2025-53779 ferme l'élévation directe de *BadSuccessor*, mais l'abus de dMSA reste possible pour qui contrôle à la fois le dMSA et le compte cible. Le contrôle des délégations reste donc obligatoire.

La baseline ne change que par revue : une mise à jour automatique masquerait les régressions.

### 4.5 Archive de preuves

```text
evidence-<AAAAMMJJ>-<commit>/
├── manifest.sha256        # empreinte de chaque fichier
├── manifest.sha256.sig    # signature détachée
├── context.json           # commit, bundle, versions, opérateur, fenêtre
├── ansible/               # passage 1 et passage 2 (changed=0)
├── pester/                # NUnitXml
├── rempart/               # collecte, analyse, diff, empreinte du binaire
├── pki/                   # chaîne, CRL, OCSP, PV de cérémonie
└── events/                # activation et clôture d'EXC-01
```

- Signature par une clé de zone isolée **distincte d'ANS01**, détenue par un administrateur T0.
- Stockage en écriture unique. Les archives réelles ne sont **jamais** publiées sur le dépôt public.
- Aucun secret dans les journaux (`no_log: true`) ; contrôle de fuite avant scellement.

## 5. Hygiène du dépôt public

| Versionné | Exclu |
|---|---|
| Rôles, playbooks, tests, documentation | Secrets, mots de passe, keytabs, clés privées |
| Inventaire d'exemple (`lab.local`, `10.10.x.0/24`) | Inventaire réel |
| Baseline fictive | Collectes, baselines et preuves réelles |
| Version et empreinte de Rempart | Binaire Rempart |
| GPO revues et nettoyées | Exports bruts contenant SID, noms ou chemins réels |

## 6. Points à valider et risques ouverts

| ID | Point | Jalon |
|---|---|---|
| V1 | Authentification Kerberos armée depuis ANS01 avec `svc-deploy-t0` sous Protected Users | J1/J2 |
| V2 | Comportement de WinRM HTTPS + Kerberos sur WS2025 avec l'EE retenu | J1 |
| V3 | Idempotence des tâches AD CS, GPO et silos | J3/J4 |
| V4 | Compatibilité des GPO de durcissement avec WS2025 | J4 |
| V5 | Syntaxe de Rempart v4.0.0 et règles `RMP-ACL-026/027` | J5 |
| V6 | Disponibilité hors ligne de toutes les dépendances (test sans route Internet) | J1 |
| V7 | Build Packer complet sur vSphere (démarrage EFI, VMware Tools, WinRM HTTPS) | J1 |
| V8 | Règles N1 à N8 vérifiées par des tests positifs et de refus | J0 (simulés), J4 (réels) |
| V9 | VyOS Rolling : syntaxe de `network/vyos-fw-dac01.cfg`, ordre des 6 cartes | J0 |
| V10 | WS2025 sur vSphere 7 (hors support) : OS invité de repli, build Packer | J1 |

## 7. Jalons

| Jalon | Contenu | Terminé quand |
|---|---|---|
| J0 | Port groups `DAC-*`, `FW-DAC01`, `ANS01` ([procédure](J0-RESEAU.md)) | `dac_probe.py` sans échec, F2 prouvé, Internet coupé |
| J1 | Bundle offline, image WS2025, WinRM HTTPS | VM reconstruite sans Internet |
| J2 | Forêt, DC, OU, comptes ([procédure](J2-AD.md)) | `changed=0` au second passage |
| J3 | PKI 2 niveaux, OCSP | Chaîne et révocation prouvées |
| J4 | GPO, FAST, silos | Refus inter-tiers démontrés |
| J5 | Rempart, preuves | Une régression injectée fait échouer le pipeline |
