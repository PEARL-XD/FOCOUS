# Run the same checks on a Windows workstation without launching a device.
$ErrorActionPreference = 'Stop'
$previousJava = $env:JAVA_HOME
Push-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
try {
    $jdk = flutter config --list | Select-String '^\s*jdk-dir:\s*(.+)$' | Select-Object -First 1
    if ($jdk) {
        $candidate = $jdk.Matches[0].Groups[1].Value.Trim()
        if (Test-Path -LiteralPath (Join-Path $candidate 'bin\java.exe')) { $env:JAVA_HOME = $candidate }
    }
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Flutter could not fetch dependencies.' }
    flutter analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Flutter analysis failed.' }
    flutter test --no-pub --reporter expanded
    if ($LASTEXITCODE -ne 0) { throw 'A Flutter test failed.' }
    flutter build apk --debug --no-pub
    if ($LASTEXITCODE -ne 0) { throw 'Android compilation failed.' }

    # Flutter rewrites the ignored file on each build. Escape drive separators
    # only in its two generated SDK paths so lint can check all property files.
    Set-Location -LiteralPath android
    $file = (Resolve-Path -LiteralPath local.properties).Path
    $raw = [IO.File]::ReadAllText($file)
    $fixed = $raw -replace '(?m)^((?:sdk\.dir|flutter\.sdk)=[A-Za-z]):(?=\\\\)', '$1\:'
    if ($fixed -cne $raw) {
        [IO.File]::WriteAllText($file, $fixed, [Text.UTF8Encoding]::new($false))
    }
    & .\gradlew.bat :app:testDebugUnitTest :app:lintDebug --console=plain
    if ($LASTEXITCODE -ne 0) { throw 'Android tests or lint failed.' }
} finally {
    $env:JAVA_HOME = $previousJava
    Pop-Location
}
