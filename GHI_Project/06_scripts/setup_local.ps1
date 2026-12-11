<#  GHI — Préparation du poste (à lancer UNE fois, PowerShell en administrateur)
    1. crée l'arborescence C:\GHI\data\{raw,manual,logs,tmp}
    2. donne au compte de service SQL Server le droit de lire les CSV (BULK INSERT)
    3. installe les dépendances Python
#>
param(
    [string]$DataRoot = "C:\GHI\data",
    [string]$ProjectRoot = "C:\GHI\GHI_Project",
    [string]$SqlServiceAccount = "NT Service\MSSQLSERVER"   # instance nommée : "NT Service\MSSQL`$SQLEXPRESS"
)
foreach ($d in "raw","manual","logs","tmp") { New-Item -ItemType Directory -Force -Path (Join-Path $DataRoot $d) | Out-Null }
Write-Host "Dossiers créés sous $DataRoot"

# droit de lecture pour BULK INSERT (le fichier est lu par le service SQL Server, pas par SSIS)
icacls $DataRoot /grant "${SqlServiceAccount}:(OI)(CI)RX" /T | Out-Null
Write-Host "Lecture accordée à $SqlServiceAccount sur $DataRoot"

$py = (Get-Command python -ErrorAction SilentlyContinue).Source
if ($py) {
    & $py -m pip install --upgrade pip
    & $py -m pip install -r (Join-Path $ProjectRoot "02_python\requirements.txt")
    Write-Host "Python : $py  -> à reporter dans la variable SSIS User::PythonExe"
} else { Write-Warning "Python introuvable dans le PATH : installer Python 3.10+ puis relancer." }
