param(
    [ValidateSet('build','server','client','test')][string]$Mode='client',
    [string]$User='',
    [string]$Jdk,
    [string]$Iverilog='iverilog',
    [string]$Vvp='vvp',
    [ValidateNotNullOrEmpty()][string]$BindAddress='127.0.0.1',
    [ValidateRange(1,65535)][int]$ServerPort=5000
)
$ErrorActionPreference='Stop'

function Invoke-Checked([string]$Executable,[string[]]$Arguments) {
    & $Executable @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Executable exited with code $LASTEXITCODE" }
}

Push-Location $PSScriptRoot
try {
    $config = Join-Path $PSScriptRoot 'target/rtl/launcher.json'
    if ($Mode -eq 'build' -or $Mode -eq 'test') {
        if (-not $Jdk) {
            $javaProbe = & {
                $ErrorActionPreference = 'Continue'
                & java -XshowSettings:properties -version 2>&1
                if ($LASTEXITCODE -ne 0) {
                    throw 'Java could not start. Set -Jdk to the JDK 26 installation directory.'
                }
            }
            $line = $javaProbe | Select-String '^\s*java\.home\s*=\s*(.+)$'
            if (-not $line) { throw 'Set -Jdk to the JDK 26 installation directory.' }
            $Jdk = $line.Matches[0].Groups[1].Value.Trim()
        }
        $Jdk = (Resolve-Path -LiteralPath $Jdk).Path
        $java = Join-Path $Jdk 'bin/java.exe'
        $javac = Join-Path $Jdk 'bin/javac.exe'
        $jar = Join-Path $Jdk 'bin/jar.exe'
        $srcZip = Join-Path $Jdk 'lib/src.zip'
        if (-not (Test-Path -LiteralPath $srcZip)) {
            throw 'The selected JDK must include lib/src.zip.'
        }
        if ($Iverilog -eq 'iverilog' -and -not (Get-Command iverilog -ErrorAction SilentlyContinue) -and
                (Test-Path 'D:/iverilog/bin/iverilog.exe')) {
            $Iverilog = 'D:/iverilog/bin/iverilog.exe'
        }
        if ($Vvp -eq 'vvp' -and -not (Get-Command vvp -ErrorAction SilentlyContinue) -and
                (Test-Path 'D:/iverilog/bin/vvp.exe')) {
            $Vvp = 'D:/iverilog/bin/vvp.exe'
        }
        $Iverilog = (Get-Command -Name $Iverilog -CommandType Application -ErrorAction Stop).Source
        $Vvp = (Get-Command -Name $Vvp -CommandType Application -ErrorAction Stop).Source
        $build = Join-Path $PSScriptRoot 'target/rtl'
        $jdkSrc = Join-Path $build 'jdk-source'
        $patched = Join-Path $build 'java-base'
        $app = Join-Path $build 'app'
        New-Item -ItemType Directory -Force $jdkSrc,$patched,$app | Out-Null
    
        $entry = 'java.base/com/sun/crypto/provider/ML_KEM.java'
        Push-Location $jdkSrc
        try { Invoke-Checked $jar @('xf', $srcZip, $entry) }
        finally { Pop-Location }
        $sourceFile = Join-Path $jdkSrc $entry
        $source = [IO.File]::ReadAllText($sourceFile)
        $hooks = [ordered]@{
            'implKyberNtt\(poly, montZetasForVectorNttArr\);' =
                'RtlNtt.transform(poly, false);'
            'implKyberInverseNtt\(poly, montZetasForVectorInverseNttArr\);' =
                'RtlNtt.transform(poly, true);'
        }
        foreach ($hook in $hooks.GetEnumerator()) {
            if ([regex]::Matches($source, $hook.Key).Count -ne 1) {
                throw 'Unsupported ML-KEM provider source. Use JDK 26.0.2.1.'
            }
            $source = [regex]::Replace($source, $hook.Key, $hook.Value)
        }
        [IO.File]::WriteAllText($sourceFile, $source)
        $bridge = Join-Path $PSScriptRoot 'patch/com/sun/crypto/provider/RtlNtt.java'
        Invoke-Checked $javac @('--patch-module', "java.base=$(Join-Path $jdkSrc 'java.base')",
                                 '-d', $patched, $sourceFile, $bridge)
        $javaSources = (Get-ChildItem -LiteralPath 'src/main/java/messenger' -Filter '*.java').FullName
        Invoke-Checked $javac (@('-encoding','UTF-8','--release','24','-d', $app) + $javaSources)
        $image = Join-Path $build 'mlkem-ntt-e2.vvp'
        Invoke-Checked $Iverilog @('-g2012', '-s', 'mlkem_ntt_tb', '-o', $image,
                                    'rtl/butterfly_e2_hy3281.sv', 'rtl/mlkem_ntt_tb.sv')
        @{
            java = $java
            javac = $javac
            app = $app
            patched = $patched
            image = $image
            vvp = $Vvp
        } | ConvertTo-Json | Set-Content -LiteralPath $config -Encoding UTF8
        if ($Mode -eq 'build') { return }
    }
    if (-not (Test-Path -LiteralPath $config)) {
        throw 'Run .\run.ps1 build before launching the server and clients.'
    }
    $runtime = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    $jvmArgs = @(
        '--enable-native-access=ALL-UNNAMED',
        '--patch-module', "java.base=$($runtime.patched)",
        "-Dpqc.rtl.image=$($runtime.image)",
        "-Dpqc.vvp=$($runtime.vvp)"
    )
    $classpath = "$($runtime.app);lib/*"
    switch ($Mode) {
        'server' {
            Invoke-Checked $runtime.java ($jvmArgs + @(
                '-cp', $classpath, 'messenger.ServerMain', "$ServerPort", $BindAddress
            ))
        }
        'client' {
            $arguments = $jvmArgs + @('-cp',$classpath,'messenger.ClientApp')
            if ($User) { $arguments += $User }
            Invoke-Checked $runtime.java $arguments
        }
        'test' {
            $testClasses = 'target/rtl/test-classes'
            New-Item -ItemType Directory -Force $testClasses | Out-Null
            $tests = (Get-ChildItem src/test/java -Recurse -Filter '*.java').FullName
            Invoke-Checked $runtime.javac (@('-encoding','UTF-8','--release','24',
                '-cp',$classpath,'-d',$testClasses) + $tests)
            Invoke-Checked $runtime.java ($jvmArgs + @('-cp',"$classpath;$testClasses",
                'org.junit.platform.console.ConsoleLauncher','execute','--scan-class-path','--fail-if-no-tests'))
        }
    }
} finally { Pop-Location }
