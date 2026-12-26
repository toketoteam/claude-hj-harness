# HJ 검토 작업공간 v2 (pwsh 7)
# <study 폴더>\<NN>_<task명>\ 안에 original/candidate/snapshot.json 을 만들고, 원본 변경을 해시로 감지한다.
# 사용: pwsh -NoProfile -File <이 파일> -Action <New|Add|Renew|Check|Diff|Compare> -Task "<NN_task명 또는 절대경로>" [-Files "작업본 기준 경로1,경로2"]
param(
    [Parameter(Mandatory)][ValidateSet('New', 'Add', 'Renew', 'Check', 'Diff', 'Compare')]$Action,
    [Parameter(Mandatory)][string]$Task,
    [string[]]$Files,
    [string]$ConfigFile = (Join-Path $PSScriptRoot 'hj-config.json')
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
[Text.Encoding]::RegisterProvider([Text.CodePagesEncodingProvider]::Instance)

$cfg = Get-Content -LiteralPath $ConfigFile -Raw -Encoding utf8 | ConvertFrom-Json
$root = (Get-Item -LiteralPath $cfg.dev).FullName.TrimEnd('\')
$reviewRoot = (Get-Item -LiteralPath $cfg.study).FullName.TrimEnd('\')

function Test-Under($p, $dir) { ($p.TrimEnd('\') + '\').StartsWith($dir.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) }
function Get-SafePath($parent, $rel) {
    if (!$rel -or [IO.Path]::IsPathRooted($rel) -or $rel -match '(^|[\\/])\.\.?([\\/]|$)|:') { throw "잘못된 상대경로: $rel" }
    [IO.Path]::Combine($parent, $rel)
}
function Get-HashOrMissing($p) {
    if (Test-Path -LiteralPath $p -PathType Leaf) { return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
    if (Test-Path -LiteralPath $p) { throw "파일만 지정하세요: $p" }
    'MISSING'
}
function Read-Text($p) {
    $b = [IO.File]::ReadAllBytes($p)
    $bom = $b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF
    try {
        $t = [Text.UTF8Encoding]::new($false, $true).GetString($b)
        $e = if ($bom) { 'UTF-8(BOM)' } else { 'UTF-8' }
        if ($bom) { $t = $t.Substring(1) }
    } catch { $t = [Text.Encoding]::GetEncoding(949).GetString($b); $e = 'MS949' }
    $eol = if ($t.Contains("`r`n")) { 'CRLF' } elseif ($t.Contains("`n")) { 'LF' } else { '-' }
    [pscustomobject]@{ enc = $e; eol = $eol; lines = @($t -split "`r?`n") }
}

# task 폴더 결정
$dir = if ([IO.Path]::IsPathRooted($Task)) { [IO.Path]::GetFullPath($Task).TrimEnd('\') } else { [IO.Path]::GetFullPath((Join-Path $reviewRoot $Task)).TrimEnd('\') }
if (!(Test-Under $dir $reviewRoot) -or $dir -eq $reviewRoot -or (Test-Under $dir $root)) { throw "task 폴더는 $reviewRoot 아래여야 합니다: $dir" }
if ($Action -eq 'New' -and (Split-Path $dir -Leaf) -notmatch '^\d{2}_') { throw "task 폴더 이름은 <NN>_<task명> 형식입니다 (예: 01_검색조건추가): $dir" }

$Files = @($Files | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().Trim('"', "'").Replace('/', '\') } | Where-Object { $_ } | ForEach-Object {
        if ([IO.Path]::IsPathRooted($_) -and (Test-Under $_ $root)) { $_.Substring($root.Length + 1) } else { $_ }
    } | Select-Object -Unique)
$manifest = Join-Path $dir 'snapshot.json'

function Add-Items($list) {
    foreach ($rel in $list) {
        $p = Get-SafePath $root $rel
        $h = Get-HashOrMissing $p
        foreach ($part in 'original', 'candidate') {
            $q = Get-SafePath (Join-Path $dir $part) $rel
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($q))
            if ($h -ne 'MISSING') { [IO.File]::Copy($p, $q, $false) }
        }
        [pscustomobject]@{ file = $rel; hash = $h }
    }
}
function Save-Manifest($list, $created) {
    [pscustomobject]@{ project = $root; created = $created; items = @($list) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifest -Encoding utf8
}
function Show-Items($list) { foreach ($i in $list) { "  {0}  {1}" -f $(if ($i.hash -eq 'MISSING') { '신규' } else { '복사' }), $i.file } }

if ($Action -eq 'New') {
    if (!$Files) { throw '-Files 로 대상 파일을 지정하세요 (작업본 기준 경로)' }
    foreach ($x in 'snapshot.json', 'original', 'candidate') {
        if (Test-Path -LiteralPath (Join-Path $dir $x)) { throw "이미 검토본이 있습니다. 파일 추가는 Add, 원본이 바뀌었으면 Renew: $dir" }
    }
    [void][IO.Directory]::CreateDirectory($dir)
    $items = @(Add-Items $Files)
    Save-Manifest $items (Get-Date -Format s)
    "task 폴더: $dir"; Show-Items $items
    return
}

if (!(Test-Path -LiteralPath $manifest)) { throw "snapshot.json 이 없습니다: $dir" }
$m = Get-Content -LiteralPath $manifest -Raw -Encoding utf8 | ConvertFrom-Json
if ($m.project -ne $root) { throw "다른 프로젝트의 검토본입니다: $($m.project)" }
$items = @($m.items)

if ($Action -eq 'Add') {
    $new = @($Files | Where-Object { $_ -notin $items.file })
    if (!$new) { '추가할 새 파일이 없습니다'; return }
    $added = @(Add-Items $new)
    Save-Manifest ($items + $added) $m.created
    Show-Items $added
    return
}

if ($Action -eq 'Renew') {
    # 기존 검토본은 _이전검토본_<시각> 으로 옮겨 보관하고, 현재 원본으로 새로 만든다
    $keep = Join-Path $dir ('_이전검토본_' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [void][IO.Directory]::CreateDirectory($keep)
    foreach ($x in 'original', 'candidate', 'snapshot.json') {
        $s = Join-Path $dir $x
        if (Test-Path -LiteralPath $s) { Move-Item -LiteralPath $s -Destination $keep }
    }
    $items = @(Add-Items $items.file)
    Save-Manifest $items (Get-Date -Format s)
    "이전 검토본 보관: $keep"; "현재 원본 기준으로 다시 만듦. 이전 candidate 의 변경을 옮기세요."; Show-Items $items
    return
}

if ($Action -eq 'Compare') {
    # 반영 후 대조: 현재 원본 vs candidate(HJ-REVIEW 표시 줄 제외)
    foreach ($i in $items) {
        $cur = Get-SafePath $root $i.file
        $cand = Get-SafePath (Join-Path $dir 'candidate') $i.file
        $orig = Get-SafePath (Join-Path $dir 'original') $i.file
        if (!(Test-Path -LiteralPath $cur)) { "[$($i.file)] 원본에 파일이 없음"; continue }
        if (!(Test-Path -LiteralPath $cand)) { "[$($i.file)] candidate 가 없음"; continue }
        $c = Read-Text $cur; $k = Read-Text $cand
        $kl = @($k.lines | Where-Object { $_ -notmatch 'HJ-REVIEW' })
        $d = @(Compare-Object -ReferenceObject $c.lines -DifferenceObject $kl -SyncWindow 1000 -CaseSensitive)
        if (Test-Path -LiteralPath $orig) {
            $o = Read-Text $orig
            if ($o.enc -ne $c.enc) { "[$($i.file)] 경고: 인코딩 변경 $($o.enc) -> $($c.enc)" }
            if ($o.eol -ne $c.eol) { "[$($i.file)] 경고: 줄바꿈 변경 $($o.eol) -> $($c.eol)" }
        }
        if (!$d.Count) { "[$($i.file)] 일치: 원본 = candidate(HJ-REVIEW 줄 제외)"; continue }
        "[$($i.file)] 차이 $($d.Count)줄 (부분 승인이면 정상일 수 있음)"
        $d | Select-Object -First 20 | ForEach-Object { "    $(if ($_.SideIndicator -eq '<=') { '원본에만' } else { '후보에만' }) : $($_.InputObject)" }
        if ($d.Count -gt 20) { "    ... 외 $($d.Count - 20)줄" }
    }
    return
}

# Check / Diff
$changed = 0
foreach ($i in $items) {
    $o = Get-SafePath (Join-Path $dir 'original') $i.file
    if ((Get-HashOrMissing (Get-SafePath $root $i.file)) -ne $i.hash) { "원본 변경 감지: $($i.file)"; $changed++ }
    elseif ($i.hash -ne 'MISSING' -and (Get-HashOrMissing $o) -ne $i.hash) { "보관본 변경 감지: $($i.file)"; $changed++ }
}
if ($Action -eq 'Check') {
    if ($changed) { "불일치 $changed 건. 반영 전에 사용자에게 확인하세요. (원본이 바뀌었으면 Renew)"; exit 1 }
    "원본 일치 ($($items.Count)개)"; return
}
$code = Get-Command code -ErrorAction Ignore
foreach ($i in $items) {
    $o = Get-SafePath (Join-Path $dir 'original') $i.file
    $q = Get-SafePath (Join-Path $dir 'candidate') $i.file
    if (!(Test-Path -LiteralPath $q)) { "candidate 없음: $q"; continue }
    if ($code) { if ($i.hash -eq 'MISSING') { & code $q } else { & code --diff $o $q } }
    "비교: $o  <->  $q"
}
if ($changed) { "주의: 원본이 스냅샷 이후 바뀌었습니다 ($changed 건)" }
