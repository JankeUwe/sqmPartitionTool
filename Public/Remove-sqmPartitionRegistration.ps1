<#
.SYNOPSIS
    Entfernt eine Tabelle aus der sqmPartitionTool-Wartungsregistrierung.

.DESCRIPTION
    Setzt IsActive=0 (Standard, reversibel - die Historie/Konfiguration bleibt erhalten und die
    Tabelle kann jederzeit wieder aktiviert werden) oder loescht den Registry-Eintrag ganz
    (-Purge). Die Tabelle SELBST bleibt in jedem Fall partitioniert - dies entfernt nur die
    automatische Wartung durch sqm_ExtendPartitionWindow/sqm_RetirePartitionWindow, keine
    Partitionierungs-DDL wird rueckgaengig gemacht. Um die Partitionierung selbst zu entfernen:
    Remove-sqmTablePartitioning (loescht dabei auch den Registry-Eintrag).

.PARAMETER SqlInstance
    Ziel-Instanz.
.PARAMETER DatabaseName
    Datenbank der Tabelle.
.PARAMETER SchemaName
    Schema.
.PARAMETER TableName
    Tabellenname.
.PARAMETER Purge
    Loescht den Registry-Eintrag vollstaendig statt nur IsActive=0 zu setzen.
.PARAMETER LocalOnly
    Ohne Wirkung (seit 1.21 wird die Registry ueber die AG repliziert), bleibt fuer bestehende Skripte.
.PARAMETER SqlCredential
    Optionales PSCredential.

.EXAMPLE
    Remove-sqmPartitionRegistration -SqlInstance "SQL01" -DatabaseName "Sales" -SchemaName "dbo" -TableName "OrderHistory"

.EXAMPLE
    Remove-sqmPartitionRegistration -SqlInstance "SQL01" -DatabaseName "Sales" -SchemaName "dbo" -TableName "OrderHistory" -Purge

.NOTES
    Benoetigt: dbatools, Invoke-sqmLogging (sqmSQLTool).
#>
function Remove-sqmPartitionRegistration
{
	[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
	[OutputType([PSCustomObject])]
	param (
		[Parameter(Mandatory = $true, Position = 0)]
		[string]$SqlInstance,

		[Parameter(Mandatory = $true)]
		[string]$DatabaseName,

		[Parameter(Mandatory = $true)]
		[string]$SchemaName,

		[Parameter(Mandatory = $true)]
		[string]$TableName,

		[Parameter(Mandatory = $false)]
		[switch]$Purge,

		[Parameter(Mandatory = $false)]
		[switch]$LocalOnly,

		[Parameter(Mandatory = $false)]
		[System.Management.Automation.PSCredential]$SqlCredential
	)

	$functionName = $MyInvocation.MyCommand.Name
	$action = if ($Purge) { "Registry-Eintrag fuer '$SchemaName.$TableName' endgueltig loeschen" }
	else { "'$SchemaName.$TableName' deaktivieren (IsActive=0)" }

	if (-not $PSCmdlet.ShouldProcess($DatabaseName, $action)) { return }

	$filter = "DatabaseName = $(_sqmLit $DatabaseName) AND SchemaName = $(_sqmLit $SchemaName) AND TableName = $(_sqmLit $TableName)"
	$sql = if ($Purge) { "DELETE FROM dbo.sqm_PartitionRegistry WHERE $filter;" }
	else { "UPDATE dbo.sqm_PartitionRegistry SET IsActive = 0 WHERE $filter;" }

	try
	{
		# Zustaendige Registry-Datenbank (auf dem Primary), dazu lokal beschreibbare Altbestaende
		$target = Resolve-sqmRegistryTarget $SqlInstance $DatabaseName '' $SqlCredential
		$places = @{}
		$tc = _sqmSqlParams $target.Instance $SqlCredential
		$tableName = "$(_sqmQn $target.Database).dbo.sqm_PartitionRegistry"
		$hasTarget = Invoke-DbaQuery @tc -Database master -As PSObject -Query "SELECT CASE WHEN OBJECT_ID($(_sqmLit $tableName), 'U') IS NULL THEN 0 ELSE 1 END AS T;"
		if ([int]$hasTarget.T -eq 1) { $places["$($target.Instance)|$($target.Database)"] = @($target.Instance, $target.Database) }
		foreach ($db in @(Get-sqmRegistryDatabaseList $SqlInstance '' $SqlCredential | Where-Object { $_.Writable }))
		{
			$places["$SqlInstance|$($db.Name)"] = @($SqlInstance, $db.Name)
		}
		$c = _sqmSqlParams $SqlInstance $SqlCredential
		$legacy = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT CASE WHEN OBJECT_ID(N'master.dbo.sqm_PartitionRegistry', N'U') IS NULL THEN 0 ELSE 1 END AS T;"
		if ([int]$legacy.T -eq 1) { $places["$SqlInstance|master"] = @($SqlInstance, 'master') }

		foreach ($place in $places.Values)
		{
			$pc = _sqmSqlParams $place[0] $SqlCredential
			Invoke-DbaQuery @pc -Database $place[1] -Query $sql
		}
		Invoke-sqmLogging -Message "$action - erfolgreich." -FunctionName $functionName -Level "INFO"
	}
	catch
	{
		$msg = "Fehler bei '$action': $($_.Exception.Message)"
		Invoke-sqmLogging -Message $msg -FunctionName $functionName -Level "ERROR"
		throw
	}

	return [PSCustomObject]@{
		DatabaseName = $DatabaseName
		SchemaName   = $SchemaName
		TableName    = $TableName
		Purged       = [bool]$Purge
	}
}
