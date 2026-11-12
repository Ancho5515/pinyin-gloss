#requires -Version 7.0
[CmdletBinding()]
param([bool]$SelfContained = $true, [switch]$BackgroundOnly, [string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$artifactDirectory = [IO.Path]::GetFullPath((Join-Path $root 'artifacts'))
$out = if (!$OutputDirectory) { Join-Path $artifactDirectory 'pinyin-gloss-win-x64' }
    elseif ([IO.Path]::IsPathRooted($OutputDirectory)) { [IO.Path]::GetFullPath($OutputDirectory) }
    else { [IO.Path]::GetFullPath((Join-Path $root $OutputDirectory)) }
function Get-DotnetSdkVersion {
    param([string]$Executable)

    if (!(Test-Path -LiteralPath $Executable -PathType Leaf -ErrorAction SilentlyContinue)) { return }
    $reader = $null
    try {
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Executable))
        if ($reader.ReadUInt16() -ne 0x5a4d) { return }
        $reader.BaseStream.Position = 0x3c
        $reader.BaseStream.Position = $reader.ReadUInt32()
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne 0x8664) { return }
    } catch { return }
    finally { if ($reader) { $reader.Dispose() } }

    $PSNativeCommandUseErrorActionPreference = $false
    try {
        $reportedVersion = & $Executable --version 2>$null
        if ($LASTEXITCODE -eq 0) { return [version]$reportedVersion }
    } catch { return }
}

function Resolve-DotnetSdk {
    param([string]$RepositoryRoot)

    $sdkVersion = [version]'10.0.403'
    $sdkFolder = "dotnet-$sdkVersion-x64"
    $toolsRoot = $env:DEVTOOLS_ROOT
    if (!$toolsRoot) { $toolsRoot = [Environment]::GetEnvironmentVariable('DEVTOOLS_ROOT', 'User') }
    if ($toolsRoot) {
        $sharedDotnet = [IO.Path]::Combine($toolsRoot, $sdkFolder, 'dotnet.exe')
        if ((Get-DotnetSdkVersion $sharedDotnet) -eq $sdkVersion) { return $sharedDotnet }
    }
    foreach ($command in @(Get-Command dotnet.exe -CommandType Application -All -ErrorAction SilentlyContinue)) {
        $version = Get-DotnetSdkVersion $command.Source
        if ($version -ge $sdkVersion -and $version.Major -eq $sdkVersion.Major) { return $command.Source }
    }

    $toolchain = [IO.Path]::GetFullPath((Join-Path $RepositoryRoot 'artifacts/toolchain'))
    $localSdk = Join-Path $toolchain $sdkFolder
    $localDotnet = Join-Path $localSdk 'dotnet.exe'
    if (Test-Path -LiteralPath $localSdk) {
        if ((Get-DotnetSdkVersion $localDotnet) -eq $sdkVersion) { return $localDotnet }
        throw "项目 SDK 目录已存在但不可用，请改名后重试。$localSdk"
    }
    foreach ($directory in @((Split-Path -Parent $toolchain), $toolchain)) {
        if ((Test-Path -LiteralPath $directory) -and ((Get-Item -LiteralPath $directory -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "项目 SDK 下载目录不能是链接。$directory"
        }
    }

    $stage = New-Item -ItemType Directory -Path (Join-Path $toolchain ('sdk-' + [guid]::NewGuid().ToString('N'))) -Force
    try {
        $archive = Join-Path $stage.FullName 'sdk.zip'
        $expanded = Join-Path $stage.FullName 'sdk'
        $ProgressPreference = 'SilentlyContinue'
        Write-Host "正在下载并校验 .NET SDK $sdkVersion x64。"
        Invoke-WebRequest -Uri "https://dotnetcli.blob.core.windows.net/dotnet/Sdk/$sdkVersion/dotnet-sdk-$sdkVersion-win-x64.zip" -OutFile $archive -UseBasicParsing
        $expectedHash = '7a114c318fa7f1d9822991b534b2814d0e78386ceda816b371f5141acefe741d87ccb606ede06cadac8f9ac5070e32b708a67bbd1619ff5e5a7858a27874ef48'
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA512).Hash -ne $expectedHash) {
            throw '.NET SDK ZIP 的 SHA512 校验失败。'
        }
        Expand-Archive -LiteralPath $archive -DestinationPath $expanded
        if ((Get-DotnetSdkVersion (Join-Path $expanded 'dotnet.exe')) -ne $sdkVersion) { throw '下载的 .NET SDK 不可用。' }

        $resolvedSdk = (Resolve-Path -LiteralPath $expanded).ProviderPath
        if ((Split-Path -Parent $resolvedSdk) -ne $stage.FullName -or (Split-Path -Parent $localSdk) -ne $toolchain) {
            throw '项目 SDK 安装路径超出工具目录。'
        }
        try { [IO.Directory]::Move($resolvedSdk, $localSdk) }
        catch { if ((Get-DotnetSdkVersion $localDotnet) -ne $sdkVersion) { throw } }
        return $localDotnet
    } finally {
        $directory = Get-Item -LiteralPath $stage.FullName -Force
        if ($directory.Parent.FullName -ne $toolchain -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '项目 SDK 临时目录超出工具目录。' }
        Remove-Item -LiteralPath $directory.FullName -Recurse -Force
    }
}

function Invoke-Dotnet {
    param([string[]]$Arguments)
    $PSNativeCommandUseErrorActionPreference = $false
    $savedEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        & $dotnetExecutable @Arguments 2>&1 | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "dotnet 执行失败（退出码 $LASTEXITCODE），已停止。" }
    } finally { [Console]::OutputEncoding = $savedEncoding }
}
Push-Location -LiteralPath $root
try {
    $dotnetExecutable = Resolve-DotnetSdk $root
    Write-Host "使用 .NET SDK：$dotnetExecutable"
    Invoke-Dotnet -Arguments @('test','tests/PinyinGloss.Tests','-c','Release','-m:1','-p:UseSharedCompilation=false')
    if ($env:OS -eq 'Windows_NT') {
        $testOptions = @()
        if ($BackgroundOnly) {
            $testOptions = @('--filter', 'Category!=InteractiveDesktop&Category!=DesktopCapture')
            Write-Output '后台验证：不运行可见窗口或桌面采集测试；这些项目仍需另行验收。'
        }
        Invoke-Dotnet -Arguments (@('test','tests/PinyinGloss.Windows.Tests','-c','Release','-m:1','-p:UseSharedCompilation=false') + $testOptions)
    }
    $out = $out.TrimEnd([IO.Path]::DirectorySeparatorChar)
    if (!$out.StartsWith($artifactDirectory + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw '发布目录必须位于仓库 artifacts 内' }
    $parent = Split-Path -Parent $out
    while ($parent) {
        if ((Test-Path -LiteralPath $parent) -and ((Get-Item -LiteralPath $parent).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw '发布目录的父目录不能是链接' }
        if ($parent -eq $artifactDirectory) { break }
        $parent = Split-Path -Parent $parent
    }
    if (Test-Path -LiteralPath $out) {
        $item = Get-Item -LiteralPath $out
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '发布目录不能是链接' }
        if (Get-ChildItem -LiteralPath $out -Recurse -Force | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } | Select-Object -First 1) { throw '发布目录内不能包含链接' }
    }
    $running = Get-Process -Name 'PinyinGloss.Desktop','PinyinGloss.CandidateReader' -ErrorAction SilentlyContinue |
        Where-Object { !$_.Path -or $_.Path.StartsWith($out + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) }
    if ($running) { throw '发布目录中的程序仍在运行，请先退出 Pinyin Gloss 再发布。' }
    # 原位更新程序文件，保留 LLM、安装清单及其他已有数据。
    Invoke-Dotnet -Arguments @('publish','src/PinyinGloss.Desktop','-c','Release','-r','win-x64','--self-contained',$SelfContained.ToString().ToLowerInvariant(),'-o',$out,'-m:1','-p:UseSharedCompilation=false')
    Invoke-Dotnet -Arguments @('publish','src/PinyinGloss.CandidateReader','-c','Release','-r','win-x64','--self-contained',$SelfContained.ToString().ToLowerInvariant(),'-o',(Join-Path $out 'reader'),'-m:1','-p:UseSharedCompilation=false')
    foreach ($file in @('README.md','LICENSE','THIRD_PARTY_NOTICES.md')) { Copy-Item $file $out -Force }
    Copy-Item 'third-party' $out -Recurse -Force
    Copy-Item 'docs' $out -Recurse -Force
    $setupScripts = Join-Path $out 'scripts'
    New-Item -ItemType Directory -Path $setupScripts -Force | Out-Null
    Copy-Item 'scripts/Setup-Llm.ps1','scripts/Get-LlamaRuntime.ps1' $setupScripts
    Copy-Item 'Setup-LLM.cmd' $out
    # Include exact redistributable runtime-pack notices, when exposed by the restored packs.
    $assets = Get-Content 'src/PinyinGloss.Desktop/obj/project.assets.json' -Raw | ConvertFrom-Json
    foreach ($folder in $assets.packageFolders.PSObject.Properties.Name) {
        foreach ($package in $assets.libraries.PSObject.Properties.Name) {
            if ($package -notmatch '^Microsoft\.(NETCore|WindowsDesktop)\.App\.Runtime\.') { continue }
            $path = Join-Path $folder $package.ToLowerInvariant()
            if (Test-Path $path) {
                $dest = Join-Path $out ('third-party/' + ($package -replace '/', '-'))
                New-Item $dest -ItemType Directory -Force | Out-Null
                Get-ChildItem $path -File -Recurse | Where-Object { $_.Name -match 'license|notice' } | ForEach-Object { Copy-Item $_.FullName $dest -Force }
            }
        }
    }
    Write-Output "已发布到目录：$out"
} finally {
    Pop-Location
}
