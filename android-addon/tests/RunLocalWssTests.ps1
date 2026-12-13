# Run from PowerShell with JDK 17 and Node on the machine. No device or network access required.
param(
    [string]$JavaHome = $env:JAVA_HOME,
    [string]$AndroidJar,
    [string]$JsonJar
)
$ErrorActionPreference = 'Stop'
if (!$JavaHome) { throw "Specify -JavaHome or set JAVA_HOME for this process" }
if ([bool]$AndroidJar -ne [bool]$JsonJar) { throw "Specify both -AndroidJar and -JsonJar for the optional client tests" }
$javac = (Resolve-Path -LiteralPath (Join-Path $JavaHome 'bin/javac.exe')).Path
$java = (Resolve-Path -LiteralPath (Join-Path $JavaHome 'bin/java.exe')).Path
if ($AndroidJar) {
    $AndroidJar = (Resolve-Path -LiteralPath $AndroidJar).Path
    $JsonJar = (Resolve-Path -LiteralPath $JsonJar).Path
}
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$tempRoot = (Resolve-Path -LiteralPath $env:TEMP).Path
$name = 'cheater-local-wss-' + [guid]::NewGuid().ToString('N')
$tempPath = Join-Path $tempRoot $name
$classes = (New-Item -ItemType Directory -Path $tempPath).FullName
Push-Location -LiteralPath $repo
try {
    $src = 'android-addon/src/com/turboio/addon'
    $sources = @("$src/dsh/DshClient.java", "$src/bridge/BridgeProtocol.java",
        "$src/bridge/LocalWssBridge.java", "$src/bridge/LocalWssServer.java")
    & $javac --release 8 -encoding UTF-8 -d $classes @sources
    if ($LASTEXITCODE) { throw "Bridge compilation failed ($LASTEXITCODE)" }
    & $javac -encoding UTF-8 -cp $classes -d $classes android-addon/tests/LocalWssServerTest.java
    if ($LASTEXITCODE) { throw "Loopback test compilation failed ($LASTEXITCODE)" }
    & $java -cp $classes com.turboio.addon.bridge.LocalWssServerTest
    if ($LASTEXITCODE) { throw "Loopback test failed ($LASTEXITCODE)" }
    foreach ($test in 'LocalWssBridgeContractTest', 'HostProfilesTest') {
        & node "android-addon/tests/$test.mjs"
        if ($LASTEXITCODE) { throw "$test failed ($LASTEXITCODE)" }
    }
    if ($AndroidJar) {
        $cp = "$classes;$JsonJar;$AndroidJar"
        $sources = @("$src/assistant/CortrixClient.java", "$src/assistant/McpConnectionStore.java",
            "$src/assistant/SecretStore.java", "$src/knowledge/KnowledgeRetrieval.java",
            "$src/captions/CloudTts.java", "$src/common/BoundedJson.java")
        $tests = 'DshClientTest', 'CloudTtsTest', 'CortrixClientTest'
        foreach ($test in $tests) { $sources += "android-addon/tests/$test.java" }
        & $javac -encoding UTF-8 -source 8 -target 8 -cp $cp -d $classes @sources
        if ($LASTEXITCODE) { throw "Client test compilation failed ($LASTEXITCODE)" }
        foreach ($test in $tests) {
            & $java -cp $cp "com.turboio.addon.$test" "$src/assistant/McpSettings.java"
            if ($LASTEXITCODE) { throw "$test failed ($LASTEXITCODE)" }
        }
    } else {
        Write-Output 'SKIP optional DSH, CloudTts and Cortrix client tests (JARs omitted)'
    }
} finally {
    Pop-Location
    $actual = (Resolve-Path -LiteralPath $classes).Path
    if ($actual -eq $tempPath -and (Split-Path $actual -Parent) -eq $tempRoot -and (Split-Path $actual -Leaf) -eq $name) {
        Remove-Item -LiteralPath $actual -Force -Recurse
    }
}
