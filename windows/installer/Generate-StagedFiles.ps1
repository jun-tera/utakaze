<#
.SYNOPSIS
  Generate-StagedFiles.ps1 — MSI に入れる可変分のファイル一覧
  （StagedFiles.wxi）を、ステージング済みフォルダから生成する。

  対象：
  - ステージ直下の DLL のうち、Utakaze.wxs 側で明示した2本
    （UtakazeTSF.dll／UtakazeCore.dll）を除くもの
    ＝ Swift ランタイム DLL 群 → INSTALLFOLDER
  - Resources\ 配下の全ファイル → 対応するフォルダ
    （layouts／code-tables 以外の小フォルダが出てきたら、
    Utakaze.wxs の Directory 追加が要るためエラーで止める）

  コンポーネント GUID は生成のたびに新規発行する（ステージング
  成果物は使い捨ての前提。恒常的な配布では GUID の固定化が要る
  ことは installer/README.md に残す）。
#>
param(
    [Parameter(Mandatory = $true)][string]$StageDir,
    [Parameter(Mandatory = $true)][string]$OutFile
)

$ErrorActionPreference = 'Stop'

function Escape-Xml([string]$s) {
    return $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;')
}

function Sanitize-Id([string]$s) {
    return ($s -replace '[^A-Za-z0-9_]', '_')
}

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('<?xml version="1.0" encoding="utf-8"?>')
$lines.Add('<!-- Generate-StagedFiles.ps1 の生成物。手で直さない -->')
$lines.Add('<Include>')
$lines.Add('  <Fragment>')
$lines.Add('    <ComponentGroup Id="StagedComponents">')

$components = New-Object System.Collections.Generic.List[string]

function Add-FileComponent([string]$fullPath, [string]$dirId, [string]$relId) {
    $id = Sanitize-Id $relId
    $guid = [guid]::NewGuid().ToString('B').ToUpper()
    $src = Escape-Xml $fullPath
    $name = Escape-Xml ([IO.Path]::GetFileName($fullPath))
    $components.Add("      <Component Id=`"Cmp_$id`" Directory=`"$dirId`" Guid=`"$guid`" Win64=`"yes`">")
    $components.Add("        <File Id=`"Fil_$id`" Name=`"$name`" Source=`"$src`" KeyPath=`"yes`" />")
    $components.Add('      </Component>')
    $lines.Add("      <ComponentRef Id=`"Cmp_$id`" />")
}

# Swift ランタイム DLL 群（ステージ直下）
$explicit = @('UtakazeTSF.dll', 'UtakazeCore.dll', 'UtakazeSettings.exe')
Get-ChildItem -Path $StageDir -Filter *.dll -File | ForEach-Object {
    if ($explicit -notcontains $_.Name) {
        Add-FileComponent $_.FullName 'INSTALLFOLDER' ("root_" + $_.Name)
    }
}

# Resources 配下
$resourcesRoot = Join-Path $StageDir 'Resources'
if (Test-Path $resourcesRoot) {
    $dirMap = @{
        ''            = 'RESOURCESDIR'
        'layouts'     = 'LAYOUTSDIR'
        'code-tables' = 'CODETABLESDIR'
    }
    Get-ChildItem -Path $resourcesRoot -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($resourcesRoot.Length + 1)
        $relDir = Split-Path $rel -Parent
        if (-not $dirMap.ContainsKey($relDir)) {
            throw "Resources\$relDir に対応する Directory が Utakaze.wxs にありません"
        }
        Add-FileComponent $_.FullName $dirMap[$relDir] ("res_" + $rel)
    }
}

$lines.Add('    </ComponentGroup>')
foreach ($c in $components) { $lines.Add($c) }
$lines.Add('  </Fragment>')
$lines.Add('</Include>')

Set-Content -Path $OutFile -Value $lines -Encoding UTF8
Write-Host "generated $OutFile ($($components.Count / 3) components)"
