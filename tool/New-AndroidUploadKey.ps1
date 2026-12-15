[CmdletBinding()]
param(
    [string]$KeytoolPath = 'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe'
)

$ErrorActionPreference = 'Stop'
$repoPath = Split-Path -Parent $PSScriptRoot
$propertiesPath = Join-Path $repoPath 'android\key.properties'
$signingPath = Join-Path $repoPath 'android\upload-keystore'
$keystorePath = Join-Path $signingPath 'coetus-upload.jks'
if ((Test-Path -LiteralPath $propertiesPath) -or (Test-Path -LiteralPath $keystorePath)) {
    throw 'Signing files already exist. Reuse or restore them; this tool never overwrites a key.'
}
if (-not (Test-Path -LiteralPath $KeytoolPath -PathType Leaf)) {
    throw 'keytool was not found. Pass -KeytoolPath with your JDK keytool.exe path.'
}
New-Item -ItemType Directory -Path $signingPath -Force | Out-Null
$randomBytes = New-Object byte[] 32
$rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($randomBytes) } finally { $rng.Dispose() }
$password = ([BitConverter]::ToString($randomBytes)).Replace('-', '').ToLowerInvariant()
$previousPassword = [Environment]::GetEnvironmentVariable('COETUS_UPLOAD_KEY_PASSWORD', 'Process')
try {
    [Environment]::SetEnvironmentVariable('COETUS_UPLOAD_KEY_PASSWORD', $password, 'Process')
    # Save recovery material before keytool starts, so an interrupted process
    # never leaves a generated key whose random password has been lost.
    $properties = @(
        'storeFile=upload-keystore/coetus-upload.jks'
        "storePassword=$password"
        'keyAlias=coetus-upload'
        "keyPassword=$password"
    ) -join "`n"
    [System.IO.File]::WriteAllText($propertiesPath, $properties, [System.Text.UTF8Encoding]::new($false))
    # Windows PowerShell represents native stderr as ErrorRecord even when
    # keytool succeeds. Its output stays in the ignored log; check the exit code.
    $ErrorActionPreference = 'Continue'
    & $KeytoolPath -genkeypair -keystore $keystorePath -storetype JKS `
        -alias coetus-upload -keyalg RSA -keysize 3072 -validity 10000 `
        -dname 'CN=Coetus Upload, O=Coetus' `
        -storepass:env COETUS_UPLOAD_KEY_PASSWORD -keypass:env COETUS_UPLOAD_KEY_PASSWORD *> (Join-Path $signingPath 'key-generation.private.log')
    $keytoolExit = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    if ($keytoolExit -ne 0) { throw 'keytool failed. Preserve key.properties and inspect the ignored local signing log.' }
    Write-Output 'Upload key created locally. Signing files are ignored by Git.'
    Write-Output 'Before publishing, save the keystore and key.properties in your own protected backup outside this computer.'
} finally {
    [Environment]::SetEnvironmentVariable('COETUS_UPLOAD_KEY_PASSWORD', $previousPassword, 'Process')
    $password = $null
    [Array]::Clear($randomBytes, 0, $randomBytes.Length)
}
