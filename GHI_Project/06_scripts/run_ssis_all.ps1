<#  GHI — Exécution des packages SSIS en ligne de commande (sans Visual Studio)
    Usage :  powershell -ExecutionPolicy Bypass -File run_ssis_all.ps1
    Adapter le bloc CONFIGURATION ; les valeurs sont injectées dans chaque package via /SET.
#>
# ======================= CONFIGURATION =======================
$ProjectRoot = "C:\GHI\GHI_Project"
$DataRoot    = "C:\GHI\data"
$PythonExe   = (Get-Command python -ErrorAction SilentlyContinue).Source   # ou chemin complet
$SqlServer   = "localhost"                                                  # ex. localhost\SQLEXPRESS
$ConnStr     = "Data Source=$SqlServer;Initial Catalog=GHI_DW;Provider=MSOLEDBSQL.1;Integrated Security=SSPI;Auto Translate=False;"
$OdbcConnStr = "Driver={ODBC Driver 17 for SQL Server};Server=$SqlServer;Database=GHI_DW;Trusted_Connection=yes;"
$Packages = @("P02_Load_Staging_Raw","P03_Clean_Staging","P04_Load_DW")
#$Packages    = @("P01_Extract_Sources","P02_Load_Staging_Raw","P03_Clean_Staging","P04_Load_DW","P05_DataScience_ML")
# =============================================================

$dtexec = (Get-Command dtexec -ErrorAction SilentlyContinue).Source
if (-not $dtexec) {
    $dtexec = Get-ChildItem "C:\Program Files\Microsoft SQL Server\*\DTS\Binn\DTExec.exe" -ErrorAction SilentlyContinue |
              Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $dtexec) { Write-Error "DTExec.exe introuvable : installer SQL Server Integration Services (ou exécuter les packages dans Visual Studio)."; exit 1 }
if (-not $PythonExe) { Write-Error "python.exe introuvable : renseigner `$PythonExe."; exit 1 }

function SetVar([string]$name, [string]$value) {
    # dtexec : /SET \Package.Variables[User::X].Properties[Value];"valeur;avec;points-virgules"
    return " /SET \Package.Variables[User::$name].Properties[Value];`"$value`""
}
foreach ($p in $Packages) {
    $file = Join-Path $ProjectRoot "04_ssis\$p.dtsx"
    Write-Host "`n=== $p ===" -ForegroundColor Cyan
    $line = "/F `"$file`"" + (SetVar "ConnStr" $ConnStr)
    if ($p -in @("P01_Extract_Sources","P02_Load_Staging_Raw","P05_DataScience_ML")) { $line += SetVar "DataRoot" $DataRoot }
    if ($p -in @("P01_Extract_Sources","P05_DataScience_ML")) {
        $line += (SetVar "ProjectRoot" $ProjectRoot) + (SetVar "PythonExe" $PythonExe) }
    if ($p -eq "P05_DataScience_ML") { $line += SetVar "OdbcConnStr" $OdbcConnStr }
    $line += " /Rep EW"
    # Start-Process transmet la ligne telle quelle (guillemets conservés)
    $proc = Start-Process -FilePath $dtexec -ArgumentList $line -NoNewWindow -Wait -PassThru
    if ($proc.ExitCode -ne 0) { Write-Error "$p a échoué (code $($proc.ExitCode)). Consulter etl.LoadLog et etl.DQReport."; exit $proc.ExitCode }
}
Write-Host "`nChargement terminé. Ouvrir 05_powerbi\GHI_Observatoire.pbip puis Actualiser." -ForegroundColor Green
