param(
    [Parameter(Mandatory = $true)]
    [string]$Notes
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$pubspecPath = Join-Path $projectRoot 'pubspec.yaml'
$versionLine = Select-String -Path $pubspecPath -Pattern '^version:\s+(\d+(?:\.\d+){1,3})\+(\d+)\s*$' | Select-Object -First 1
if ($null -eq $versionLine) {
    throw 'La version de pubspec.yaml doit être au format X.Y.Z+BUILD.'
}
$version = $versionLine.Matches[0].Groups[1].Value
$buildNumber = [int]$versionLine.Matches[0].Groups[2].Value

$isccCandidates = @(
    (Get-Command ISCC.exe -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source -First 1),
    'C:\Program Files\Inno Setup 7\ISCC.exe',
    'C:\Program Files (x86)\Inno Setup 6\ISCC.exe',
    'C:\Program Files\Inno Setup 6\ISCC.exe'
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
if (-not $isccCandidates) {
    throw 'Inno Setup 6 (ISCC.exe) est introuvable. Installe Inno Setup puis relance ce script.'
}
$iscc = $isccCandidates | Select-Object -First 1

Push-Location $projectRoot
try {
    & flutter build windows --release "--dart-define=APP_VERSION=$version" "--dart-define=APP_BUILD_NUMBER=$buildNumber"
    if ($LASTEXITCODE -ne 0) { throw "flutter build windows a échoué ($LASTEXITCODE)." }

    & $iscc "/DMyAppVersion=$version" (Join-Path $projectRoot 'KirikouBF.iss')
    if ($LASTEXITCODE -ne 0) { throw "La compilation Inno Setup a échoué ($LASTEXITCODE)." }
} finally {
    Pop-Location
}

$installer = Join-Path $projectRoot "installer\KirikouBF-Setup-$version.exe"
if (-not (Test-Path -LiteralPath $installer)) {
    throw "Installateur compilé introuvable : $installer"
}
$hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
$manifest = [ordered]@{
    version = $version
    build_number = $buildNumber
    file_name = [IO.Path]::GetFileName($installer)
    sha256 = $hash
    release_notes = $Notes
}
$manifestPath = Join-Path $projectRoot 'installer\latest.json'
$json = $manifest | ConvertTo-Json -Depth 4
[IO.File]::WriteAllText($manifestPath, $json, [Text.UTF8Encoding]::new($false))

Write-Host "Installateur : $installer"
Write-Host "Manifeste   : $manifestPath"
Write-Host 'Copie les deux fichiers vers le dossier media/desktop_updates/ du serveur.'
