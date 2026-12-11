<#  GHI - Exécution de P02, P03, P04 sans /SET
    Les valeurs par défaut des variables dans les .dtsx (ConnStr, DataRoot) sont déjà
    celles de la configuration locale : localhost / GHI_DW / C:\GHI\data.
    Usage :  powershell -ExecutionPolicy Bypass -File run_ssis_P02_P04.ps1
#>
$ProjectRoot = "C:\GHI\GHI_Project"
$Packages    = @("P02_Load_Staging_Raw","P03_Clean_Staging","P04_Load_DW")

$dtexec = (Get-Command dtexec -ErrorAction SilentlyContinue).Source
if (-not $dtexec) {
    $dtexec = Get-ChildItem "C:\Program Files\Microsoft SQL Server\*\DTS\Binn\DTExec.exe" -ErrorAction SilentlyContinue |
              Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $dtexec) { Write-Error "DTExec.exe introuvable."; exit 1 }

foreach ($p in $Packages) {
    $file = Join-Path $ProjectRoot "04_ssis\$p.dtsx"
    Write-Host "`n=== $p ===" -ForegroundColor Cyan
    $line = "/F `"$file`" /Rep EW"
    $proc = Start-Process -FilePath $dtexec -ArgumentList $line -NoNewWindow -Wait -PassThru
    if ($proc.ExitCode -ne 0) { Write-Error "$p a échoué (code $($proc.ExitCode)). Consulter etl.LoadLog et etl.DQReport."; exit $proc.ExitCode }
}
Write-Host "`nChargement terminé. Lancer 01_sql\06_verification.sql puis actualiser Power BI." -ForegroundColor Green
