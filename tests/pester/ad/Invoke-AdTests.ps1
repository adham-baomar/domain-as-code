<#
.SYNOPSIS
    Lance les tests AD et écrit un rapport NUnitXml. Rend le nombre de réussites et d'échecs.
#>
[CmdletBinding()]
param(
    [string]$DomainName = 'lab.local',
    [string]$OutputPath = "$PSScriptRoot\ad-results.xml",
    [version]$PesterVersion = '5.9.1'
)

$ErrorActionPreference = 'Stop'
Import-Module Pester -RequiredVersion $PesterVersion

$config = New-PesterConfiguration
$config.Run.Container = New-PesterContainer -Path "$PSScriptRoot\AD.Tests.ps1" -Data @{ DomainName = $DomainName }
$config.Run.PassThru = $true
$config.TestResult.Enabled = $true
$config.TestResult.OutputFormat = 'NUnitXml'
$config.TestResult.OutputPath = $OutputPath
$config.Output.Verbosity = 'Detailed'

$run = Invoke-Pester -Configuration $config
[pscustomobject]@{
    Passed = $run.PassedCount
    Failed = $run.FailedCount + $run.FailedBlocksCount + $run.FailedContainersCount
    Names  = @($run.Failed | ForEach-Object { $_.ExpandedPath })
}
