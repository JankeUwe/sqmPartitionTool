<#
.SYNOPSIS
    Veraltet seit 1.21: fuehrt nur noch Move-sqmPartitionRegistry aus.

.DESCRIPTION
    Die Registry liegt seit 1.21 in einer eigenen Datenbank, die Mitglied der Verfuegbarkeitsgruppe
    ist - ein Abgleich zwischen Replikaten entfaellt. -TargetInstance und -NoDelete werden ignoriert.

.PARAMETER SqlInstance
    Instanz, deren Eintraege geprueft werden.
.PARAMETER TargetInstance
    Ohne Wirkung.
.PARAMETER NoDelete
    Ohne Wirkung.
.PARAMETER SqlCredential
    Optionales PSCredential.

.EXAMPLE
    Sync-sqmPartitionRegistry -SqlInstance "SQL01"
#>
function Sync-sqmPartitionRegistry
{
	[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
	param (
		[Parameter(Mandatory = $true)]
		[string]$SqlInstance,

		[Parameter(Mandatory = $false)]
		[string[]]$TargetInstance,

		[Parameter(Mandatory = $false)]
		[switch]$NoDelete,

		[Parameter(Mandatory = $false)]
		[System.Management.Automation.PSCredential]$SqlCredential
	)

	Write-Warning 'Sync-sqmPartitionRegistry ist veraltet (die Registry wird ueber die AG repliziert) - es wird Move-sqmPartitionRegistry ausgefuehrt.'
	$p = @{ SqlInstance = $SqlInstance }
	if ($SqlCredential) { $p['SqlCredential'] = $SqlCredential }
	Move-sqmPartitionRegistry @p
}
