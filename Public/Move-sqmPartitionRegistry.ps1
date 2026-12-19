<#
.SYNOPSIS
    Bringt Registry-Eintraege in die richtige Registry-Datenbank (Uebernahme aus master).

.DESCRIPTION
    Uebernimmt Eintraege aus master.dbo.sqm_PartitionRegistry (Versionen vor 1.21) und aus
    Registry-Datenbanken, deren AG-Zugehoerigkeit nicht mehr zur Benutzerdatenbank passt
    (z.B. Datenbank wurde nachtraeglich in eine AG aufgenommen). Vorhandene Eintraege am Ziel
    werden nie ueberschrieben.

    Aus master uebernimmt eine Instanz nur Datenbanken, die nicht in einer AG sind oder deren
    Primary sie ist. Ist alles uebernommen, wird die alte Tabelle in
    sqm_PartitionRegistry_migrated_<Zeitstempel> umbenannt (nicht geloescht).

    Wird von Register-sqmPartitionTable und den Job-Funktionen automatisch ausgefuehrt.

.PARAMETER SqlInstance
    Instanz, deren Eintraege geprueft werden.
.PARAMETER RegistryDatabase
    Basisname der Registry-Datenbank (Standard: der auf der Instanz gespeicherte, sonst sqmAdmin).
    Ein neuer Name wird auf der Instanz gespeichert und die Eintraege werden dorthin verschoben.
.PARAMETER SqlCredential
    Optionales PSCredential.

.EXAMPLE
    Move-sqmPartitionRegistry -SqlInstance "SQL01" -WhatIf

.EXAMPLE
    Move-sqmPartitionRegistry -SqlInstance "SQL01" -RegistryDatabase "DBAdmin"
#>
function Move-sqmPartitionRegistry
{
	[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
	[OutputType([PSCustomObject])]
	param (
		[Parameter(Mandatory = $true, Position = 0)]
		[string]$SqlInstance,

		[Parameter(Mandatory = $false)]
		[string]$RegistryDatabase,

		[Parameter(Mandatory = $false)]
		[System.Management.Automation.PSCredential]$SqlCredential
	)

	$functionName = $MyInvocation.MyCommand.Name
	$c = _sqmSqlParams $SqlInstance $SqlCredential
	$oldBase = Get-sqmRegistryBaseName $SqlInstance $SqlCredential
	$base = if ($RegistryDatabase) { $RegistryDatabase } else { $oldBase }
	if ($RegistryDatabase -and $PSCmdlet.ShouldProcess($SqlInstance, "Registry-Datenbankname '$base' speichern"))
	{
		Set-sqmRegistryBaseName $SqlInstance $base $SqlCredential
	}

	$sources = [System.Collections.Generic.List[string]]::new()
	foreach ($b in (@($base, $oldBase) | Select-Object -Unique))
	{
		foreach ($db in @(Get-sqmRegistryDatabaseList $SqlInstance $b $SqlCredential | Where-Object { $_.Writable }))
		{
			if (-not $sources.Contains($db.Name)) { $sources.Add($db.Name) }
		}
	}
	$legacy = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT CASE WHEN OBJECT_ID(N'master.dbo.sqm_PartitionRegistry', N'U') IS NULL THEN 0 ELSE 1 END AS T;"
	if ([int]$legacy.T -eq 1) { $sources.Add('master') }

	foreach ($source in $sources)
	{
		$rows = @(Invoke-DbaQuery @c -Database $source -As PSObject -Query 'SELECT * FROM dbo.sqm_PartitionRegistry;')
		$complete = $true
		foreach ($row in $rows)
		{
			$label = "$($row.DatabaseName).$($row.SchemaName).$($row.TableName)"
			try
			{
				$target = Resolve-sqmRegistryTarget $SqlInstance $row.DatabaseName $base $SqlCredential
				if ($target.Instance -eq $SqlInstance -and $target.Database -eq $source) { continue }
				$place = "$($target.Instance) / $($target.Database)"

				if ($source -eq 'master' -and $target.Instance -ne $SqlInstance)
				{
					# Fuer diese Datenbank ist der Primary massgeblich - hier nur pruefen, ob sie angekommen ist
					$tc = _sqmSqlParams $target.Instance $SqlCredential
					$there = $null
					try { $there = Invoke-DbaQuery @tc -Database $target.Database -As PSObject -Query "SELECT 1 AS X FROM dbo.sqm_PartitionRegistry WHERE DatabaseName = $(_sqmLit $row.DatabaseName) AND SchemaName = $(_sqmLit $row.SchemaName) AND TableName = $(_sqmLit $row.TableName);" }
					catch { $there = $null }
					if (-not $there)
					{
						$complete = $false
						[PSCustomObject]@{ Table = $label; Source = $source; Target = $place; Status = 'PendingOnPrimary' }
					}
					continue
				}

				if (-not $PSCmdlet.ShouldProcess($label, "Registry-Eintrag von '$source' nach '$place' verschieben"))
				{
					$complete = $false
					[PSCustomObject]@{ Table = $label; Source = $source; Target = $place; Status = 'WhatIf' }
					continue
				}
				Initialize-sqmRegistryDatabase $target $SqlCredential
				Copy-sqmRegistryRow $row $target $SqlCredential
				if ($source -ne 'master')
				{
					Invoke-DbaQuery @c -Database $source -Query "DELETE FROM dbo.sqm_PartitionRegistry WHERE RegistryId = $([int]$row.RegistryId);"
				}
				Invoke-sqmLogging -Message "Registry-Eintrag '$label' von '$source' nach '$($target.Database)' uebernommen." -FunctionName $functionName -Level 'INFO'
				[PSCustomObject]@{ Table = $label; Source = $source; Target = $place; Status = 'Moved' }
			}
			catch
			{
				$complete = $false
				Write-Warning "Registry-Eintrag '$label' konnte nicht uebernommen werden: $($_.Exception.Message)"
				Invoke-sqmLogging -Message "Uebernahme '$label' fehlgeschlagen: $($_.Exception.Message)" -FunctionName $functionName -Level 'ERROR'
				[PSCustomObject]@{ Table = $label; Source = $source; Target = $null; Status = "Failed: $($_.Exception.Message)" }
			}
		}

		if ($source -eq 'master' -and $complete -and $PSCmdlet.ShouldProcess($SqlInstance, 'Alte Tabelle master.dbo.sqm_PartitionRegistry umbenennen'))
		{
			Invoke-DbaQuery @c -Database master -Query "EXEC sys.sp_rename N'dbo.sqm_PartitionRegistry', N'sqm_PartitionRegistry_migrated_$(Get-Date -Format 'yyyyMMddHHmmssfff')';"
			Invoke-sqmLogging -Message "master.dbo.sqm_PartitionRegistry auf '$SqlInstance' vollstaendig uebernommen und umbenannt." -FunctionName $functionName -Level 'INFO'
		}
	}
}
