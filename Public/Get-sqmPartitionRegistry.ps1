<#
.SYNOPSIS
    Liest die Eintraege aus der Registry-Datenbank (Standard sqmAdmin, je AG eine).

.DESCRIPTION
    Zeigt, welche Tabellen ueber sqmPartitionTool partitioniert und fuer die automatische
    Wartung (Erweiterung/Retention) registriert sind. Ohne Filter werden alle Eintraege der
    Instanz zurueckgegeben (auch IsActive=0).

.PARAMETER SqlInstance
    Ziel-Instanz.
.PARAMETER DatabaseName
    Filtert auf eine Datenbank.
.PARAMETER SchemaName
    Filtert auf ein Schema (setzt -DatabaseName voraus, um eindeutig zu sein - wird sonst
    ignoriert wenn mehrdeutig).
.PARAMETER TableName
    Filtert auf eine Tabelle.
.PARAMETER ActiveOnly
    Nur IsActive=1 Eintraege.
.PARAMETER SqlCredential
    Optionales PSCredential.

.EXAMPLE
    Get-sqmPartitionRegistry -SqlInstance "SQL01"

.EXAMPLE
    Get-sqmPartitionRegistry -SqlInstance "SQL01" -DatabaseName "Sales" -TableName "OrderHistory"

.NOTES
    Benoetigt: dbatools. Falls sqm_PartitionRegistry noch nicht existiert, wird eine leere
    Ergebnisliste zurueckgegeben (kein Fehler).
#>
function Get-sqmPartitionRegistry
{
	[CmdletBinding()]
	[OutputType([PSCustomObject])]
	param (
		[Parameter(Mandatory = $true, Position = 0)]
		[string]$SqlInstance,

		[Parameter(Mandatory = $false)]
		[string]$DatabaseName,

		[Parameter(Mandatory = $false)]
		[string]$SchemaName,

		[Parameter(Mandatory = $false)]
		[string]$TableName,

		[Parameter(Mandatory = $false)]
		[switch]$ActiveOnly,

		[Parameter(Mandatory = $false)]
		[System.Management.Automation.PSCredential]$SqlCredential
	)

	$c = _sqmSqlParams $SqlInstance $SqlCredential

	$where = [System.Collections.Generic.List[string]]::new()
	if ($DatabaseName) { $where.Add("DatabaseName = $(_sqmLit $DatabaseName)") }
	if ($SchemaName)   { $where.Add("SchemaName = $(_sqmLit $SchemaName)") }
	if ($TableName)    { $where.Add("TableName = $(_sqmLit $TableName)") }
	if ($ActiveOnly)   { $where.Add("IsActive = 1") }
	$whereSql = if ($where.Count -gt 0) { "WHERE " + ($where -join ' AND ') } else { '' }

	$sources = @(Get-sqmRegistryDatabaseList $SqlInstance '' $SqlCredential | ForEach-Object { $_.Name })
	# Noch nicht uebernommene Alt-Eintraege mit anzeigen
	$legacy = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT CASE WHEN OBJECT_ID(N'master.dbo.sqm_PartitionRegistry', N'U') IS NULL THEN 0 ELSE 1 END AS T;"
	if ([int]$legacy.T -eq 1) { $sources += 'master' }

	$seen = @{}
	foreach ($source in $sources)
	{
		$query = "SELECT $(_sqmLit $source) AS RegistryDatabase, * FROM dbo.sqm_PartitionRegistry $whereSql ORDER BY DatabaseName, SchemaName, TableName"
		foreach ($row in @(Invoke-DbaQuery @c -Database $source -As PSObject -Query $query))
		{
			$key = "$($row.DatabaseName)|$($row.SchemaName)|$($row.TableName)"
			if ($seen.ContainsKey($key)) { continue }
			$seen[$key] = $true
			$row
		}
	}
}
