[CmdletBinding()]
param(
    [string]$Dataset,
    [string]$ExportOnly,
    [string]$Distro = 'Ubuntu',
    [ValidateSet('yolo11n.pt','yolo11m.pt')][string]$Model,
    [ValidateRange(1,500)][int]$Epochs = 30,
    [ValidateRange(320,640)][int]$ImageSize = 416,
    [ValidateRange(1,32)][int]$Batch = 4,
    [switch]$PrepareOnly
)
$ErrorActionPreference = 'Stop'
if ($ImageSize % 32 -ne 0) { throw 'ImageSize doit etre un multiple de 32.' }
if ($ExportOnly -and ($Dataset -or $PrepareOnly -or $Model)) { throw 'ExportOnly ne peut pas etre combine avec Dataset, PrepareOnly ou Model.' }
if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { throw 'Installe WSL Ubuntu avec wsl --install -d Ubuntu (PowerShell administrateur), puis redemarre.' }
if (-not $Dataset -and -not $ExportOnly) {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Choisir le dataset COCO humanoid de ton jeu'
    $dialog.Filter = 'Archives COCO ZIP (*.zip)|*.zip'
    $dialog.Multiselect = $false
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { Write-Host 'Annule.'; exit 0 }
    $Dataset = $dialog.FileName
    $dialog.Dispose()
}
function Convert-WslPath([string]$Path) {
    $converted = & wsl.exe -d $Distro -- wslpath -a -u $Path
    if ($LASTEXITCODE -ne 0) { throw 'Impossible de convertir le chemin. Verifie que la distribution Ubuntu est installee et initialisee.' }
    return ($converted -join "`n").Trim()
}
$scriptPath = Convert-WslPath (Join-Path $PSScriptRoot 'train_wsl.sh')
$resultsPath = Join-Path $PSScriptRoot 'results'
New-Item -ItemType Directory -Force -Path $resultsPath | Out-Null
$wslResults = Convert-WslPath $resultsPath
$commandArgs = @('-d', $Distro, '--', 'bash', $scriptPath)
if ($ExportOnly) {
    $checkpoint = (Resolve-Path -LiteralPath $ExportOnly).Path
    $commandArgs += @('--export-only', (Convert-WslPath $checkpoint))
} else {
    $archive = (Resolve-Path -LiteralPath $Dataset).Path
    $commandArgs += (Convert-WslPath $archive)
}
$commandArgs += @('--output', $wslResults, '--epochs', "$Epochs", '--imgsz', "$ImageSize", '--batch', "$Batch")
if ($Model) { $commandArgs += @('--model', $Model) }
if ($PrepareOnly) { $commandArgs += '--prepare-only' }
Write-Host 'Lancement de Neural Training dans WSL. Tes donnees restent sur ton PC.'
& wsl.exe @commandArgs
$exitCode = $LASTEXITCODE
if ($exitCode -ne 0) { Write-Host "Echec (code $exitCode). Les journaux/checkpoints eventuels sont dans $resultsPath"; exit $exitCode }
Write-Host "Termine. Resultats : $resultsPath"
