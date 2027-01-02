#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }
param([string]$DomainName = 'lab.local')

BeforeDiscovery {
    $dcs = @(
        @{ Dc = 'DC01'; Ip = '10.10.10.11' }
        @{ Dc = 'DC02'; Ip = '10.10.10.12' }
    )
}

BeforeAll {
    $ErrorActionPreference = 'Stop'
    $domain = Get-ADDomain -Identity $DomainName
    $forest = Get-ADForest -Identity $DomainName
    $dn = $domain.DistinguishedName
}

Describe 'Forêt et niveau fonctionnel' {
    It 'la forêt est au niveau Windows Server 2025' {
        "$($forest.ForestMode)" | Should -Be 'Windows2025Forest'
    }
    It 'le domaine est au niveau Windows Server 2025' {
        "$($domain.DomainMode)" | Should -Be 'Windows2025Domain'
    }
}

Describe 'Rôles FSMO' {
    It 'DC01 détient <_>' -ForEach 'SchemaMaster', 'DomainNamingMaster' {
        $forest.$_ | Should -Be "DC01.$DomainName"
    }
    It 'DC01 détient <_>' -ForEach 'PDCEmulator', 'RIDMaster', 'InfrastructureMaster' {
        $domain.$_ | Should -Be "DC01.$DomainName"
    }
}

Describe 'Contrôleur <Dc>' -ForEach $dcs {
    It 'est catalogue global avec la bonne adresse' {
        $c = Get-ADDomainController -Identity $Dc
        $c.IsGlobalCatalog | Should -BeTrue
        $c.IPv4Address | Should -Be $Ip
    }
    It 'réplique sans erreur' {
        $partners = @(Get-ADReplicationPartnerMetadata -Target "$Dc.$DomainName" -Partition *)
        $partners.Count | Should -BeGreaterThan 0
        @($partners | Where-Object LastReplicationResult -NE 0) | Should -BeNullOrEmpty
        @(Get-ADReplicationFailure -Target "$Dc.$DomainName" | Where-Object FailureCount -GT 0) | Should -BeNullOrEmpty
    }
    It 'partage SYSVOL et NETLOGON' {
        Test-Path "\\$Dc.$DomainName\SYSVOL" | Should -BeTrue
        Test-Path "\\$Dc.$DomainName\NETLOGON" | Should -BeTrue
    }
    It 'résout les deux DC avec son DNS interne' {
        (Resolve-DnsName "DC01.$DomainName" -Type A -Server $Ip -DnsOnly).IPAddress | Should -Contain '10.10.10.11'
        (Resolve-DnsName "DC02.$DomainName" -Type A -Server $Ip -DnsOnly).IPAddress | Should -Contain '10.10.10.12'
    }
    It 'publie les enregistrements SRV LDAP et Kerberos des deux DC' {
        foreach ($srv in "_ldap._tcp.dc._msdcs.$DomainName", "_kerberos._tcp.dc._msdcs.$DomainName") {
            $targets = (Resolve-DnsName $srv -Type SRV -Server $Ip -DnsOnly | Where-Object Type -EQ 'SRV').NameTarget
            $targets | Should -Contain "dc01.$DomainName"
            $targets | Should -Contain "dc02.$DomainName"
        }
    }
    It 'héberge la zone DNS intégrée à AD' {
        (Get-DnsServerZone -Name $DomainName -ComputerName "$Dc.$DomainName").IsDsIntegrated | Should -BeTrue
    }
}

Describe 'Tiering et comptes' {
    It 'MachineAccountQuota vaut 0' {
        (Get-ADObject -Identity $dn -Properties 'ms-DS-MachineAccountQuota').'ms-DS-MachineAccountQuota' | Should -Be 0
    }
    It "l'OU <_> existe" -ForEach 'Tier 0', 'Tier 1', 'Tier 2', 'Staging' {
        Get-ADOrganizationalUnit -Identity "OU=$_,$dn" | Should -Not -BeNullOrEmpty
    }
    It 'les nouveaux comptes machine vont dans Staging' {
        $domain.ComputersContainer | Should -Be "OU=Staging,$dn"
    }
    It '<_> est protégé et non délégable' -ForEach 'adm-t0', 'adm-t1', 'adm-t2', 'svc-deploy-t0' {
        (Get-ADUser -Identity $_ -Properties AccountNotDelegated).AccountNotDelegated | Should -BeTrue
        (Get-ADGroupMember -Identity 'Protected Users').SamAccountName | Should -Contain $_
    }
    It 'aucun compte T1 ou T2 n''administre le domaine' {
        $admins = (Get-ADGroupMember -Identity 'Domain Admins' -Recursive).SamAccountName
        $admins | Should -Not -Contain 'adm-t1'
        $admins | Should -Not -Contain 'adm-t2'
    }
    It 'la FGPP T0 est appliquée à adm-t0 et svc-deploy-t0' {
        foreach ($user in 'adm-t0', 'svc-deploy-t0') {
            $pso = Get-ADUserResultantPasswordPolicy -Identity $user
            $pso.Name | Should -Be 'PSO-T0'
            $pso.MinPasswordLength | Should -BeGreaterOrEqual 20
        }
    }
}

# Hors fenêtre de maintenance, EXC-01 doit être fermée.
Describe 'EXC-01 : svc-deploy-t0' {
    It 'est désactivé' {
        (Get-ADUser -Identity 'svc-deploy-t0').Enabled | Should -BeFalse
    }
    It "n'est membre d'aucun groupe privilégié" {
        $groups = (Get-ADPrincipalGroupMembership -Identity 'svc-deploy-t0').Name
        foreach ($g in 'Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators') {
            $groups | Should -Not -Contain $g
        }
    }
}
