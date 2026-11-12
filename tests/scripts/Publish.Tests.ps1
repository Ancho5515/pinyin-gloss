$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$testRoot = Join-Path $root ('artifacts/validation/publish-script-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $testRoot 'scripts'),(Join-Path $testRoot 'docs'),(Join-Path $testRoot 'third-party'),(Join-Path $testRoot 'src/PinyinGloss.Desktop/obj') -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'scripts/Publish.ps1') -Destination (Join-Path $testRoot 'scripts/Publish.ps1')
foreach ($file in @('README.md','LICENSE','THIRD_PARTY_NOTICES.md','Setup-LLM.cmd','docs/validation.md','third-party/notice.txt','scripts/Setup-Llm.ps1','scripts/Get-LlamaRuntime.ps1')) {
    Set-Content -LiteralPath (Join-Path $testRoot $file) -Value '验收文件'
}
Set-Content -LiteralPath (Join-Path $testRoot 'src/PinyinGloss.Desktop/obj/project.assets.json') -Value '{"packageFolders":{},"libraries":{}}'
$global:PublishTestFailBuild = $false
$global:PublishTestSdkMode = 'healthy'
$global:PublishTestSdkVersions = @{ shared = '10.0.403'; path = '10.0.404'; local = '10.0.403' }
$global:PublishTestRuntimeLog = Join-Path $testRoot 'runtime-calls.jsonl'
$global:PublishTestRunning = $false
$global:PublishTestDownloadCount = 0
$global:PublishTestBadChecksum = $true
$global:PublishTestStagedAlias = $null
$sharedTools = Join-Path $testRoot '共享 工具'
$pathSdk = Join-Path $testRoot 'PATH SDK'
$localSdk = Join-Path $testRoot 'artifacts/toolchain/dotnet-10.0.403-x64'
$fixtureDotnet = @{
    shared = Join-Path $sharedTools 'dotnet-10.0.403-x64/dotnet.exe'
    path = Join-Path $pathSdk 'dotnet.exe'
    local = Join-Path $localSdk 'dotnet.exe'
}
function Get-Process {
    if ($global:PublishTestRunning) { [pscustomobject]@{ Path = Join-Path $testRoot 'artifacts/pinyin-gloss-win-x64/PinyinGloss.Desktop.exe' } }
}
function Invoke-DotnetFixture {
    param([string]$Sdk, [string[]]$Arguments)
    $command = $Arguments[0]
    Add-Content -LiteralPath $global:PublishTestRuntimeLog -Value (ConvertTo-Json -Compress @{Command=$command;Sdk=$Sdk;DotnetRoot=$env:DOTNET_ROOT;Path=$env:PATH;CliHome=$env:DOTNET_CLI_HOME;Packages=$env:NUGET_PACKAGES})
    $global:LASTEXITCODE = 0
    if ($command -eq '--version') {
        Write-Output $global:PublishTestSdkVersions[$Sdk]
        return
    }
    if ($global:PublishTestFailBuild) { $global:LASTEXITCODE = 7; return }
    if ($global:PublishTestSdkMode -eq 'code-error') { Write-Output 'error CS1002: ; expected'; $global:LASTEXITCODE = 1; return }
    if ($global:PublishTestSdkMode -eq 'network-error') { Write-Output 'error NU1301: Unable to load the service index'; $global:LASTEXITCODE = 1; return }
    if ($global:PublishTestSdkMode -eq 'sdk-error') { Write-Output 'A compatible .NET SDK was not found.'; $global:LASTEXITCODE = 1; return }
    if ($command -eq 'publish') {
        $output = $Arguments[[Array]::IndexOf($Arguments, '-o') + 1]
        New-Item -ItemType Directory -Path $output -Force | Out-Null
        $exe = if ($Arguments[1] -like '*Desktop') { 'PinyinGloss.Desktop.exe' } else { 'PinyinGloss.CandidateReader.exe' }
        Set-Content -LiteralPath (Join-Path $output $exe) -Value '验收用外部构建器产物'
    }
}
function Invoke-SharedDotnetFixture { Invoke-DotnetFixture -Sdk shared -Arguments $args }
function Invoke-PathDotnetFixture { Invoke-DotnetFixture -Sdk path -Arguments $args }
function Invoke-LocalDotnetFixture { Invoke-DotnetFixture -Sdk local -Arguments $args }
function Invoke-WebRequest {
    param([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing)
    if ($Uri -ne 'https://dotnetcli.blob.core.windows.net/dotnet/Sdk/10.0.403/dotnet-sdk-10.0.403-win-x64.zip') { throw "下载地址错误：$Uri" }
    $global:PublishTestDownloadCount++
    Set-Content -LiteralPath $OutFile -Value 'SDK ZIP 替身'
}
function Get-FileHash {
    param([string]$LiteralPath, [string]$Algorithm = 'SHA256')
    if ($Algorithm -eq 'SHA512' -and (Split-Path -Leaf $LiteralPath) -eq 'sdk.zip') {
        $hash = if ($global:PublishTestBadChecksum) { '0' * 128 }
                else { '7a114c318fa7f1d9822991b534b2814d0e78386ceda816b371f5141acefe741d87ccb606ede06cadac8f9ac5070e32b708a67bbd1619ff5e5a7858a27874ef48' }
        return [pscustomobject]@{ Hash = $hash }
    }
    Microsoft.PowerShell.Utility\Get-FileHash -LiteralPath $LiteralPath -Algorithm $Algorithm
}
function Expand-Archive {
    param([string]$LiteralPath, [string]$DestinationPath)
    if ($global:PublishTestBadChecksum -or !(Test-Path -LiteralPath $LiteralPath -PathType Leaf)) { throw '不能解压未经校验的 ZIP' }
    New-Item -ItemType Directory -Path $DestinationPath | Out-Null
    $global:PublishTestStagedAlias = Join-Path $DestinationPath 'dotnet.exe'
    Copy-Item -LiteralPath (Join-Path $PSHOME 'pwsh.exe') -Destination $global:PublishTestStagedAlias
    Set-Alias -Name $global:PublishTestStagedAlias -Value Invoke-LocalDotnetFixture -Scope Global
}
function Get-FixtureRuntimeCalls {
    Get-Content -LiteralPath $global:PublishTestRuntimeLog | ForEach-Object { $_ | ConvertFrom-Json }
}
$savedEnvironment = @{}
foreach ($name in @('DEVTOOLS_ROOT','DOTNET_ROOT','PATH','DOTNET_CLI_HOME','NUGET_PACKAGES')) { $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
$savedLocation = (Get-Location).Path
$count = 0
try {
    $publish = Join-Path $testRoot 'scripts/Publish.ps1'
    foreach ($sdk in $fixtureDotnet.Keys) {
        $executable = $fixtureDotnet[$sdk]
        New-Item -ItemType Directory -Path (Split-Path -Parent $executable) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSHOME 'pwsh.exe') -Destination $executable
        Set-Alias -Name $executable -Value "Invoke-$($sdk)DotnetFixture"
    }
    $env:DEVTOOLS_ROOT = $sharedTools
    $env:PATH = $pathSdk
    & $publish -BackgroundOnly
    $output = Join-Path $testRoot 'artifacts/pinyin-gloss-win-x64'
    foreach ($file in @('PinyinGloss.Desktop.exe','reader/PinyinGloss.CandidateReader.exe','README.md','docs/validation.md','scripts/Setup-Llm.ps1')) {
        if (!(Test-Path -LiteralPath (Join-Path $output $file))) { throw "目录发布缺少文件：$file" }
    }
    if (Test-Path -LiteralPath ($output + '.zip')) { throw '目录发布仍生成 ZIP' }
    $count++; Write-Output 'PASS 测试后发布配套程序和文档，不生成 ZIP'
    $runtimeCalls = @(Get-FixtureRuntimeCalls)
    $firstCall = $runtimeCalls[0]
    if ($runtimeCalls.Count -ne 5 -or $firstCall.Command -ne '--version' -or ($runtimeCalls | Where-Object Sdk -ne 'shared')) { throw '未优先选择 DEVTOOLS_ROOT SDK' }
    if ($firstCall.DotnetRoot -cne $savedEnvironment.DOTNET_ROOT -or $firstCall.Path -cne $pathSdk -or $firstCall.CliHome -cne $savedEnvironment.DOTNET_CLI_HOME -or $firstCall.Packages -cne $savedEnvironment.NUGET_PACKAGES) { throw '修改了调用者的工具链环境' }
    $count++; Write-Output 'PASS DEVTOOLS_ROOT SDK 优先于可用 PATH SDK 和项目缓存'
    Set-Content -LiteralPath ($output + '.zip') -Value '已有 ZIP，不能修改'
    & $publish -BackgroundOnly
    if ((Get-Content -LiteralPath ($output + '.zip') -Raw).Trim() -ne '已有 ZIP，不能修改') { throw '目录发布触碰已有 ZIP' }
    $count++; Write-Output 'PASS 再次发布不修改已有 ZIP'

    $custom = Join-Path $testRoot 'artifacts/自定义 发布目录'
    & $publish -BackgroundOnly -OutputDirectory $custom
    if (!(Test-Path -LiteralPath (Join-Path $custom 'reader/PinyinGloss.CandidateReader.exe'))) { throw '自定义输出缺少读取器' }
    $count++; Write-Output 'PASS 含空格的自定义输出目录'

    Set-Content -LiteralPath (Join-Path $output 'llm-installation.json') -Value '已有模型清单'
    New-Item -ItemType Directory -Path (Join-Path $output 'LLM') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $output 'LLM/model.gguf') -Value '已有权重，不能改动'
    Set-Content -LiteralPath (Join-Path $output 'PinyinGloss.Desktop.exe') -Value '旧程序'
    $manifestHash = (Get-FileHash -LiteralPath (Join-Path $output 'llm-installation.json')).Hash
    $modelHash = (Get-FileHash -LiteralPath (Join-Path $output 'LLM/model.gguf')).Hash
    & $publish -BackgroundOnly
    if ((Get-FileHash -LiteralPath (Join-Path $output 'llm-installation.json')).Hash -ne $manifestHash -or (Get-FileHash -LiteralPath (Join-Path $output 'LLM/model.gguf')).Hash -ne $modelHash -or (Get-Content -LiteralPath (Join-Path $output 'PinyinGloss.Desktop.exe') -Raw).Trim() -ne '验收用外部构建器产物') { throw '更新程序时未保留已有模型和清单' }
    if (!(Test-Path -LiteralPath (Join-Path $output 'docs/validation.md')) -or (Test-Path -LiteralPath (Join-Path $output 'docs/docs'))) { throw '重复发布的文档目录错误' }
    $count++; Write-Output 'PASS 已有模型目录可重复发布，更新程序并保留模型和清单'

    $global:PublishTestRunning = $true
    Clear-Content -LiteralPath $global:PublishTestRuntimeLog
    $rejected = $false
    try { & $publish -BackgroundOnly } catch { $rejected = $_.Exception.Message -like '*请先退出*' }
    if (!$rejected -or (Get-Content -LiteralPath $global:PublishTestRuntimeLog | Select-String '"Command":"publish"') -or (Get-FileHash -LiteralPath (Join-Path $output 'LLM/model.gguf')).Hash -ne $modelHash) { throw '程序运行中仍尝试覆盖发布目录' }
    $global:PublishTestRunning = $false
    $count++; Write-Output 'PASS 正式程序运行时停止发布，不覆盖使用中的文件'

    $linkTarget = Join-Path $testRoot 'link-target'
    New-Item -ItemType Directory -Path $linkTarget -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $linkTarget 'untouched.txt') -Value '链接目标必须保留'
    New-Item -ItemType Junction -Path (Join-Path $custom 'reader-link') -Target $linkTarget | Out-Null
    $rejected = $false
    try { & $publish -BackgroundOnly -OutputDirectory $custom } catch { $rejected = $_.Exception.Message -like '*链接*' }
    if (!$rejected -or (Get-Content -LiteralPath (Join-Path $linkTarget 'untouched.txt') -Raw).Trim() -ne '链接目标必须保留') { throw '未拒绝输出目录内的链接' }
    Remove-Item -LiteralPath (Join-Path $custom 'reader-link') -Force
    $count++; Write-Output 'PASS 发布目录内的链接拒绝，链接目标保持不变'

    $rejected = $false
    try { & $publish -BackgroundOnly -OutputDirectory $testRoot } catch { $rejected = $true }
    if (!$rejected -or !(Test-Path -LiteralPath $publish)) { throw '拒绝越出 artifacts 的输出目录失败' }
    $count++; Write-Output 'PASS 输出目录越界拒绝，不删除工程'

    $rejected = $false
    try { & $publish -BackgroundOnly -OutputDirectory ((Join-Path $testRoot 'artifacts') + [IO.Path]::DirectorySeparatorChar) } catch { $rejected = $true }
    if (!$rejected -or !(Test-Path -LiteralPath (Join-Path $output 'llm-installation.json'))) { throw '拒绝 artifacts 根目录失败' }
    $count++; Write-Output 'PASS 带尾分隔符的 artifacts 根目录拒绝，已有模型清单保留'

    $global:PublishTestSdkVersions.shared = '9.0.302'
    Clear-Content -LiteralPath $global:PublishTestRuntimeLog
    & $publish -BackgroundOnly -OutputDirectory $custom
    $runtimeCalls = @(Get-FixtureRuntimeCalls)
    if ($runtimeCalls.Count -ne 6 -or $runtimeCalls[0].Sdk -ne 'shared' -or ($runtimeCalls[1..5] | Where-Object Sdk -ne 'path') -or $global:PublishTestDownloadCount -ne 0) { throw '共享 SDK 版本不匹配时未使用较新的兼容 PATH SDK' }
    $count++; Write-Output 'PASS 共享 SDK 版本不匹配时使用 PATH 的 10.0.404'

    $global:PublishTestSdkVersions.path = '9.0.302'
    Clear-Content -LiteralPath $global:PublishTestRuntimeLog
    & $publish -BackgroundOnly -OutputDirectory $custom
    $runtimeCalls = @(Get-FixtureRuntimeCalls)
    if ($runtimeCalls.Count -ne 7 -or ($runtimeCalls[2..6] | Where-Object Sdk -ne 'local') -or $global:PublishTestDownloadCount -ne 0) { throw '未复用项目内匹配的 SDK' }
    $count++; Write-Output 'PASS 环境中没有匹配 SDK 时复用项目内 SDK'

    Remove-Item -LiteralPath $fixtureDotnet.local
    [IO.Directory]::Delete($localSdk)
    $rejected = $false
    try { & $publish -BackgroundOnly -OutputDirectory $custom } catch { $rejected = $_.Exception.Message -like '*SHA512*' }
    if (!$rejected -or $global:PublishTestDownloadCount -ne 1 -or (Get-ChildItem -LiteralPath (Split-Path -Parent $localSdk) -Force)) { throw 'SDK ZIP 校验失败后未停止或未清理临时文件' }
    $count++; Write-Output 'PASS SDK ZIP 校验失败时停止并清理临时目录'

    $global:PublishTestBadChecksum = $false
    & $publish -BackgroundOnly -OutputDirectory $custom
    & $publish -BackgroundOnly -OutputDirectory $custom
    $sdkDirectories = @(Get-ChildItem -LiteralPath (Split-Path -Parent $localSdk) -Force)
    if ($global:PublishTestDownloadCount -ne 2 -or $sdkDirectories.Count -ne 1 -or !(Test-Path -LiteralPath $fixtureDotnet.local -PathType Leaf)) { throw 'SDK 自动下载、清理或二次复用失败' }
    $count++; Write-Output 'PASS 自动安装官方 SDK，清理 ZIP 并在下次发布时复用'

    foreach ($mode in @('code-error','network-error','sdk-error')) {
        $global:PublishTestSdkMode = $mode
        Clear-Content -LiteralPath $global:PublishTestRuntimeLog
        $rejected = $false
        try { & $publish -BackgroundOnly -OutputDirectory $custom } catch { $rejected = $_.Exception.Message -like '*退出码 1*' }
        $buildCalls = @(Get-FixtureRuntimeCalls | Where-Object Command -ne '--version')
        if (!$rejected -or $buildCalls.Count -ne 1 -or $global:PublishTestDownloadCount -ne 2 -or !(Test-Path -LiteralPath (Join-Path $custom 'PinyinGloss.Desktop.exe'))) { throw "构建错误处理失效：$mode" }
        $count++; Write-Output "PASS $mode 直接停止并保留已有产物"
    }
    $global:PublishTestSdkMode = 'healthy'
    $global:PublishTestFailBuild = $true
    $rejected = $false
    try { & $publish -BackgroundOnly -OutputDirectory $custom } catch { $rejected = $true }
    if (!$rejected -or !(Test-Path -LiteralPath (Join-Path $custom 'PinyinGloss.Desktop.exe'))) { throw '测试失败后仍清理或发布' }
    $count++; Write-Output 'PASS 测试失败即停止，保留已有输出'

    if ($env:DEVTOOLS_ROOT -cne $sharedTools -or $env:PATH -cne $pathSdk) { throw '修改了调用者的 DEVTOOLS_ROOT 或 PATH' }
    foreach ($name in @('DOTNET_ROOT','DOTNET_CLI_HOME','NUGET_PACKAGES')) {
        if ([Environment]::GetEnvironmentVariable($name, 'Process') -cne $savedEnvironment[$name]) { throw "修改了调用者环境：$name" }
    }
    if ((Get-Location).Path -ne $savedLocation) { throw '未恢复调用者工作目录' }
    $count++; Write-Output 'PASS 成功和失败均保留调用者工具链环境及工作目录'
    Write-Output "PASS $count 项发布脚本用例（隔离文件和替身，不联网、不运行模型）"
} finally {
    if ($global:PublishTestStagedAlias) { Remove-Alias -Name $global:PublishTestStagedAlias -Scope Global }
    Remove-Variable -Name PublishTestFailBuild,PublishTestSdkMode,PublishTestSdkVersions,PublishTestRuntimeLog,PublishTestRunning,PublishTestDownloadCount,PublishTestBadChecksum,PublishTestStagedAlias -Scope Global
    foreach ($name in $savedEnvironment.Keys) {
        if ($null -eq $savedEnvironment[$name]) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
        else { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
    }
    $directory = Get-Item -LiteralPath $testRoot -Force
    if ($directory.Parent.FullName -ne (Join-Path $root 'artifacts/validation') -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '验收目录不在仓库 artifacts/validation 内' }
    Remove-Item -LiteralPath $directory.FullName -Recurse -Force
}
