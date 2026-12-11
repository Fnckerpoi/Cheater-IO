param(
    [Parameter(Mandatory=$true)][string]$JavaBin,
    [string]$Tmg5Zip,
    [string]$Crown2Zip,
    [string]$R2Zip,
    [string]$Crown2MenuZip,
    [string]$Tmg4EarlyZip,
    [string]$Tmg4Zip
)
$ErrorActionPreference = 'Stop'
if ([bool]$Tmg4EarlyZip -xor [bool]$Tmg4Zip) { throw 'Pass -Tmg4EarlyZip and -Tmg4Zip together for the shared-name comparison.' }
$repo = (Get-Item -LiteralPath "$PSScriptRoot/../../..").FullName
if (!$Tmg5Zip) { $Tmg5Zip = "$repo/artifacts/tmg5-10611/TMG5-10611.zip" }
if (!$Crown2Zip) { $Crown2Zip = "$repo/artifacts/crown2-release/T10715-CROWN2-public-ip-ececwxwv-lab.zip" }
if (!$R2Zip) {
    $R2Zip = (Get-Item -Path "$repo/firmware-research/strix-10715-tmg5/crown2-r2-20261204/T10715-CROWN2-R2-*-lab.zip").FullName
}
$archives = @($Tmg5Zip, $Crown2Zip, $R2Zip) | ForEach-Object { (Get-Item -LiteralPath $_).FullName }
$workspace = New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) ("official-ota-localguard-" + [guid]::NewGuid()))
try {
    $compiled = New-Item -ItemType Directory -Path (Join-Path $workspace.FullName 'classes')
    $sourceRoot = "$PSScriptRoot/../../src/com/turboio/addon"
    $production = @(
        'ota/OfficialOtaBridge', 'ota/OfficialOtaGate', 'ota/OfficialOtaAuthorization', 'ota/OfficialOtaPreflightPoll',
        'ota/OfficialOtaFeed', 'ota/OtaRecoveryGuard', 'ota/OtaPackage', 'ota/OtaProfile', 'ota/OtaFirmwareCatalog', 'ota/OtaFrame', 'ota/Crown2Release',
        'common/BoundedHTTP', 'common/BoundedJson', 'host/HostBusiness'
    ) | ForEach-Object { "$sourceRoot/$_.java" }
    $shared = @(
        'Fakes', 'android/app/Application', 'android/content/ComponentName', 'android/content/Intent',
        'android/content/SharedPreferences', 'android/os/Bundle', 'android/os/Looper', 'android/os/SystemClock'
    ) | ForEach-Object { "$PSScriptRoot/../otabridge/$_.java" }
    $fixtures = (Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.java' -Recurse -File).FullName
    $catalogTest = "$PSScriptRoot/../OtaCandidateCatalogTest.java"
    $feedTest = "$PSScriptRoot/../LocalArchiveFeedTest.java"
    & (Join-Path $JavaBin 'javac') -encoding UTF-8 -d $compiled.FullName @production @shared @fixtures $catalogTest $feedTest
    if ($LASTEXITCODE -ne 0) { throw 'Cannot compile official OTA local guard test' }
    & (Join-Path $JavaBin 'java') -Xmx384m -cp $compiled.FullName com.turboio.addon.OtaCandidateCatalogTest @archives
    if ($LASTEXITCODE -ne 0) { throw 'Failed candidate catalog test' }
    & (Join-Path $JavaBin 'java') -Xmx384m -cp $compiled.FullName com.turboio.addon.LocalArchiveFeedTest $archives[2] $archives[0]
    if ($LASTEXITCODE -ne 0) { throw 'Failed local archive feed test' }

    function Invoke-GuardCase([string]$Name, [string]$Data, [string]$Marker, [string[]]$CaseArchives = @()) {
        $root = Join-Path $workspace.FullName $Data
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        & (Join-Path $JavaBin 'java') -Xmx384m "-Dota.test.root=$root" "-Dota.test.marker=$Marker" -cp $compiled.FullName com.turboio.addon.OfficialOtaLocalGuardTest $Name @archives @CaseArchives
        if ($LASTEXITCODE -ne 0) { throw "Failed official OTA local guard case: $Name" }
    }
    $localMarker = 'official-ota-local-guard.txt'
    if ($Crown2MenuZip) {
        Invoke-GuardCase 'shared-crown2' 'shared-crown2' $localMarker (Get-Item -LiteralPath $Crown2MenuZip).FullName
    }
    if ($Tmg4EarlyZip) {
        $tmg4Pair = @($Tmg4EarlyZip, $Tmg4Zip) | ForEach-Object { (Get-Item -LiteralPath $_).FullName }
        Invoke-GuardCase 'shared-tmg4' 'shared-tmg4' $localMarker $tmg4Pair
    }
    foreach ($case in @('grant-10611', 'grant-crown2', 'grant-r2', 'official-r2', 'prepare-only', 'confirmation-peer', 'switch-10715', 'read-only-source', 'wrong-archive')) {
        Invoke-GuardCase $case $case $localMarker
    }
    Invoke-GuardCase 'grant-r2' 'legacy-r2' 'official-ota-r2-guard.txt'
    # Successive builds see the same files on disk, with fresh Bridge and gate static state in each JVM.
    foreach ($case in @('select', 'restore', 'local-pending')) { Invoke-GuardCase $case 'upgrade' $localMarker }
    Invoke-GuardCase 'plain-pending' 'upgrade' ''
    Invoke-GuardCase 'plain' 'upgrade' ''
    foreach ($case in @('legacy-tap1', 'legacy-wrong-token', 'legacy-unknown-sha')) { Invoke-GuardCase $case $case '' }
} finally {
    Remove-Item -LiteralPath $workspace.FullName -Recurse -Force
}
