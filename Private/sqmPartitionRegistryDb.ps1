<#
    Private Helfer fuer die Registry-Datenbank(en).

    Regel: Die Registry einer Benutzerdatenbank liegt in einer eigenen Datenbank mit derselben
    AG-Zugehoerigkeit. Ohne AlwaysOn <Basis>, in einer AG <Basis> oder <Basis>_<AGName>.
    Der Basisname (Standard sqmAdmin) steht als Extended Property in master der Instanz.
#>

function _sqmSqlParams
{
	param ([string]$SqlInstance, [System.Management.Automation.PSCredential]$SqlCredential)
	$p = @{ SqlInstance = $SqlInstance; ErrorAction = 'Stop'; EnableException = $true }
	if ($SqlCredential) { $p['SqlCredential'] = $SqlCredential }
	return $p
}

function _sqmLit
{
	param ($Value)
	if ($null -eq $Value -or $Value -is [System.DBNull]) { return 'NULL' }
	if ($Value -is [bool]) { return [string][int]$Value }
	if ($Value -is [datetime]) { return "'" + $Value.ToString('yyyy-MM-ddTHH:mm:ss.fffffff', [cultureinfo]::InvariantCulture) + "'" }
	if ($Value -is [int] -or $Value -is [long]) { return [string]$Value }
	return "N'" + ([string]$Value).Replace("'", "''") + "'"
}

function _sqmQn { param ([string]$Name) return '[' + $Name.Replace(']', ']]') + ']' }

function Get-sqmRegistryBaseName
{
	param ([string]$SqlInstance, [System.Management.Automation.PSCredential]$SqlCredential)
	$c = _sqmSqlParams $SqlInstance $SqlCredential
	$r = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT CONVERT(SYSNAME, value) AS N FROM sys.extended_properties WHERE class = 0 AND name = N'sqm_PartitionRegistryDatabase';" | Select-Object -First 1
	if ($r -and $r.N) { return [string]$r.N }
	return [string]$script:sqmPartitionModuleConfig.RegistryDatabase
}

function Set-sqmRegistryBaseName
{
	param ([string]$SqlInstance, [string]$Name, [System.Management.Automation.PSCredential]$SqlCredential)
	if ($Name -notmatch '^[\w\- ]{1,100}$' -or $Name -in @('master', 'model', 'msdb', 'tempdb'))
	{
		throw "Ungueltiger Name fuer die Registry-Datenbank: '$Name' (keine Systemdatenbank; Buchstaben, Ziffern, _, -, Leerzeichen)."
	}
	$c = _sqmSqlParams $SqlInstance $SqlCredential
	$lit = _sqmLit $Name
	Invoke-DbaQuery @c -Database master -Query @"
IF EXISTS (SELECT 1 FROM sys.extended_properties WHERE class = 0 AND name = N'sqm_PartitionRegistryDatabase')
    EXEC sys.sp_updateextendedproperty @name = N'sqm_PartitionRegistryDatabase', @value = $lit;
ELSE
    EXEC sys.sp_addextendedproperty @name = N'sqm_PartitionRegistryDatabase', @value = $lit;
"@
}

# AG einer Datenbank auf dieser Instanz ($null = nicht in einer AG oder nicht vorhanden)
function Get-sqmDatabaseAg
{
	param ([string]$SqlInstance, [string]$Database, [System.Management.Automation.PSCredential]$SqlCredential)
	$c = _sqmSqlParams $SqlInstance $SqlCredential
	$hadr = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT CAST(ISNULL(SERVERPROPERTY('IsHadrEnabled'), 0) AS INT) AS H;" | Select-Object -First 1
	if ([int]$hadr.H -ne 1) { return $null }
	return Invoke-DbaQuery @c -Database master -As PSObject -Query @"
SELECT ag.name AS AgName, gs.primary_replica AS PrimaryReplica,
       CAST(CASE WHEN gs.primary_replica = @@SERVERNAME THEN 1 ELSE 0 END AS BIT) AS IsPrimary
FROM sys.databases d
JOIN sys.availability_replicas ar ON ar.replica_id = d.replica_id
JOIN sys.availability_groups ag ON ag.group_id = ar.group_id
LEFT JOIN sys.dm_hadr_availability_group_states gs ON gs.group_id = ag.group_id
WHERE d.name = $(_sqmLit $Database);
"@ | Select-Object -First 1
}

# Alle auf der Instanz vorhandenen, lesbaren Registry-Datenbanken
function Get-sqmRegistryDatabaseList
{
	param ([string]$SqlInstance, [string]$BaseName, [System.Management.Automation.PSCredential]$SqlCredential)
	$c = _sqmSqlParams $SqlInstance $SqlCredential
	if (-not $BaseName) { $BaseName = Get-sqmRegistryBaseName $SqlInstance $SqlCredential }
	$like = $BaseName.Replace('[', '[[]').Replace('_', '[_]').Replace('%', '[%]') + '[_]%'
	$dbs = @(Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT name AS Name, CONVERT(NVARCHAR(60), DATABASEPROPERTYEX(name, 'Updateability')) AS Upd FROM sys.databases WHERE (name = $(_sqmLit $BaseName) OR name LIKE $(_sqmLit $like)) AND state = 0 ORDER BY name;")
	foreach ($d in $dbs)
	{
		try
		{
			$t = Invoke-DbaQuery @c -Database $d.Name -As PSObject -Query "SELECT CASE WHEN OBJECT_ID(N'dbo.sqm_PartitionRegistry', N'U') IS NULL THEN 0 ELSE 1 END AS T;"
			if ([int]$t.T -eq 1) { [PSCustomObject]@{ Name = [string]$d.Name; Writable = ($d.Upd -eq 'READ_WRITE') } }
		}
		catch
		{
			# nicht lesbares Secondary
			Invoke-sqmLogging -Message "Registry-Datenbank '$($d.Name)' auf '$SqlInstance' nicht lesbar: $($_.Exception.Message)" -FunctionName 'Get-sqmRegistryDatabaseList' -Level 'VERBOSE'
		}
	}
}

# Wohin gehoert die Registry-Zeile zu $Database? Liefert Instanz (Primary), DB-Name, AG.
function Resolve-sqmRegistryTarget
{
	param ([string]$SqlInstance, [string]$Database, [string]$BaseName, [System.Management.Automation.PSCredential]$SqlCredential)

	if (-not $BaseName) { $BaseName = Get-sqmRegistryBaseName $SqlInstance $SqlCredential }
	$ag = Get-sqmDatabaseAg $SqlInstance $Database $SqlCredential
	$instance = $SqlInstance
	if ($ag -and -not $ag.IsPrimary)
	{
		if (-not $ag.PrimaryReplica -or $ag.PrimaryReplica -is [System.DBNull]) { throw "Primary der Verfuegbarkeitsgruppe '$($ag.AgName)' ist nicht ermittelbar." }
		$instance = [string]$ag.PrimaryReplica
	}
	$agName = if ($ag) { [string]$ag.AgName } else { '' }
	$suffix = if ($agName) { $agName -replace '[^\w\-]', '_' } else { 'local' }
	$suffixed = "${BaseName}_$suffix"
	$candidates = if ($agName) { @($suffixed, $BaseName) } else { @($BaseName, $suffixed) }

	$c = _sqmSqlParams $instance $SqlCredential
	$existing = @{}
	foreach ($name in $candidates)
	{
		$row = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT name FROM sys.databases WHERE name = $(_sqmLit $name);" | Select-Object -First 1
		if ($row)
		{
			$own = Get-sqmDatabaseAg $instance $name $SqlCredential
			$existing[$name] = if ($own) { [string]$own.AgName } else { '' }
		}
	}
	$found = $candidates | Where-Object { $existing.ContainsKey($_) -and $existing[$_] -eq $agName } | Select-Object -First 1
	if (-not $found)
	{
		$found = if (-not $existing.ContainsKey($BaseName)) { $BaseName } else { $suffixed }
	}
	return [PSCustomObject]@{ Instance = $instance; Database = [string]$found; AgName = $agName; BaseName = $BaseName }
}

# Legt die Registry-Datenbank an (falls noetig), nimmt sie in die AG auf und deployt Tabelle/Prozedur.
function Initialize-sqmRegistryDatabase
{
	param ($Target, [System.Management.Automation.PSCredential]$SqlCredential)

	$functionName = 'Initialize-sqmRegistryDatabase'
	$c = _sqmSqlParams $Target.Instance $SqlCredential
	$name = [string]$Target.Database
	$qn = _sqmQn $name

	$exists = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT name FROM sys.databases WHERE name = $(_sqmLit $name);" | Select-Object -First 1
	$created = $false
	if (-not $exists)
	{
		if ($Target.AgName)
		{
			$seed = Invoke-DbaQuery @c -Database master -As PSObject -Query "SELECT COUNT(*) AS N FROM sys.availability_replicas ar JOIN sys.availability_groups ag ON ag.group_id = ar.group_id WHERE ag.name = $(_sqmLit $Target.AgName) AND ar.seeding_mode_desc <> 'AUTOMATIC';"
			if ([int]$seed.N -gt 0)
			{
				throw "Verfuegbarkeitsgruppe '$($Target.AgName)' verwendet kein automatisches Seeding. Bitte die leere Datenbank $qn anlegen, manuell in die Gruppe aufnehmen und den Befehl wiederholen."
			}
		}
		Invoke-DbaQuery @c -Database master -Query "CREATE DATABASE $qn;"
		$created = $true
		Invoke-sqmLogging -Message "Registry-Datenbank '$name' auf '$($Target.Instance)' angelegt." -FunctionName $functionName -Level 'INFO'
	}

	# In die AG aufnehmen: nur selbst angelegte bzw. nach der AG benannte Datenbanken, nie eine fremde Admin-DB
	if ($Target.AgName -and -not (Get-sqmDatabaseAg $Target.Instance $name $SqlCredential))
	{
		if (-not $created -and $name -eq $Target.BaseName) { throw "Datenbank $qn ist nicht Mitglied der Verfuegbarkeitsgruppe '$($Target.AgName)'." }
		try
		{
			$backup = "sqmRegistry_$($name -replace '[^\w\-]', '_')_$(Get-Date -Format 'yyyyMMddHHmmss').bak"
			Invoke-DbaQuery @c -Database master -Query "ALTER DATABASE $qn SET RECOVERY FULL;"
			Invoke-DbaQuery @c -Database master -Query @"
DECLARE @dir NVARCHAR(4000) = CONVERT(NVARCHAR(4000), SERVERPROPERTY('InstanceDefaultBackupPath'));
IF @dir IS NULL
    EXEC master.dbo.xp_instance_regread N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer', N'BackupDirectory', @dir OUTPUT;
DECLARE @file NVARCHAR(4000) = @dir + CASE WHEN CHARINDEX('/', @dir) > 0 THEN '/' ELSE '\' END + $(_sqmLit $backup);
BACKUP DATABASE $qn TO DISK = @file WITH INIT;
"@
			Invoke-DbaQuery @c -Database master -Query "ALTER AVAILABILITY GROUP $(_sqmQn $Target.AgName) ADD DATABASE $qn;"
		}
		catch
		{
			$reason = $_.Exception.Message
			if ($created) { Invoke-DbaQuery @c -Database master -Query "DROP DATABASE $qn;" }
			throw "Datenbank $qn konnte nicht in die Verfuegbarkeitsgruppe '$($Target.AgName)' aufgenommen werden: $reason"
		}
		Invoke-sqmLogging -Message "'$name' in Verfuegbarkeitsgruppe '$($Target.AgName)' aufgenommen. Bitte in die Sicherung einbeziehen." -FunctionName $functionName -Level 'INFO'
	}

	$dir = Join-Path (Split-Path $PSScriptRoot -Parent) 'sql\registry'
	foreach ($file in (Get-ChildItem -Path $dir -Filter '*.sql' -File | Sort-Object Name))
	{
		foreach ($batch in ([regex]::Split((Get-Content -Path $file.FullName -Raw), '(?im)^\s*GO\s*$') | Where-Object { $_.Trim() }))
		{
			Invoke-DbaQuery @c -Database $name -Query $batch
		}
	}
}

# Kopiert eine Registry-Zeile in die Ziel-Datenbank, ohne einen vorhandenen Eintrag zu ueberschreiben.
function Copy-sqmRegistryRow
{
	param ($Row, $Target, [System.Management.Automation.PSCredential]$SqlCredential)
	$c = _sqmSqlParams $Target.Instance $SqlCredential
	$cols = @($Row.PSObject.Properties.Name | Where-Object { $_ -notin @('RegistryId', 'RegistryDatabase', 'RowError', 'RowState', 'Table', 'ItemArray', 'HasErrors') })
	$values = $cols | ForEach-Object { _sqmLit $Row.$_ }
	Invoke-DbaQuery @c -Database $Target.Database -Query @"
IF NOT EXISTS (SELECT 1 FROM dbo.sqm_PartitionRegistry WHERE DatabaseName = $(_sqmLit $Row.DatabaseName) AND SchemaName = $(_sqmLit $Row.SchemaName) AND TableName = $(_sqmLit $Row.TableName))
    INSERT INTO dbo.sqm_PartitionRegistry ($($cols -join ', ')) VALUES ($($values -join ', '));
"@
}
