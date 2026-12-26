# 병렬 작업 충돌 점검 (SVN / git 작업본)
# 사용: pwsh -File <이 파일> [-Assign] [-WorkingCopy <경로>]
#   -Assign : (SVN 만) 등록부 기준으로 changelist 미배정 파일을 작업ID changelist 에 배정
# 종료코드: 겹침/불일치 있으면 1, 없으면 0
param(
    [switch]$Assign,
    [string]$WorkingCopy = '{{DEV}}',
    [string]$ClaimsFile = (Join-Path $PSScriptRoot '_sessions\claims.md')
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$IgnoreChangelists = @('ignore-on-commit')
# 여러 작업이 같이 건드리는 공용 파일. 프로젝트에 맞게 추가한다 (03_병렬작업.md 3장과 같게).
$SharedPatterns = @('*SecurityConfig.java', '*application*.yml*', '*application*.properties', '*logback-spring.xml', 'pom.xml', 'build.gradle', 'package.json')

# ---- 1. 등록부 읽기 (진행/대기만) ----
$claims = @()
foreach ($line in Get-Content -LiteralPath $ClaimsFile -Encoding UTF8) {
    if ($line -notmatch '^\|') { continue }
    $cols = $line.Trim('|').Split('|') | ForEach-Object { $_.Trim() }
    if ($cols.Count -lt 3) { continue }
    if ($cols[1] -notin @('진행', '대기')) { continue }
    $patterns = $cols[2].Split(';') | ForEach-Object { ($_ -replace '\[공용\]', '').Trim() } |
        Where-Object { $_ -and $_ -notmatch '^\(' } | ForEach-Object { $_.Replace('\', '/') }
    $claims += [pscustomobject]@{ Id = $cols[0]; Patterns = @($patterns) }
}

# ---- 2. 변경 파일 목록 ----
$root = (Resolve-Path -LiteralPath $WorkingCopy).Path.TrimEnd('\')
$items = @()
$vcs = ''
for ($d = Get-Item -LiteralPath $root -Force; $d -and !$vcs; $d = $d.Parent) {
    if (Test-Path -LiteralPath (Join-Path $d.FullName '.svn')) { $vcs = 'svn' } elseif (Test-Path -LiteralPath (Join-Path $d.FullName '.git')) { $vcs = 'git' }
}
if (!$vcs) { throw "SVN 또는 git 작업본이 아닙니다: $root" }
if (!(Get-Command $vcs -ErrorAction Ignore)) { throw "$vcs 명령을 찾지 못했습니다. 명령줄 도구를 설치하세요." }

# 일부 svn 은 명령줄로 받은 한글 경로를 깨뜨리므로, 작업본으로 이동해서 상대경로(.)만 넘긴다
Push-Location -LiteralPath $root
try {
if ($vcs -eq 'svn') {
    [xml]$xml = svn status --xml .
    if ($LASTEXITCODE) { throw 'svn status 실패' }
    $groups = @(@{ Name = ''; Entries = $xml.status.target.entry })
    foreach ($cl in $xml.status.changelist) { $groups += @{ Name = $cl.name; Entries = $cl.entry } }
    foreach ($g in $groups) {
        foreach ($e in $g.Entries) {
            # 폴더 줄은 빼고 파일만 판정한다 (새 폴더가 '미등록'으로 잔뜩 나오는 것 방지)
            if (-not $e -or $e.path -eq '.' -or (Test-Path -LiteralPath $e.path -PathType Container)) { continue }
            $st = $e.'wc-status'.item
            if ($st -in @('normal', 'ignored', 'external', 'none')) { continue }
            $rel = $e.path.Replace('\', '/')
            if ($rel.StartsWith('./')) { $rel = $rel.Substring(2) }
            $items += [pscustomobject]@{ Path = $rel; Status = $st; Changelist = $g.Name; Full = $e.path }
        }
    }
} else {
    $lines = @(git -c core.quotepath=false status --porcelain -uall -- .)
    if ($LASTEXITCODE) { throw 'git status 실패' }
    foreach ($l in $lines) {
        $rel = ($l.Substring(3) -split ' -> ')[-1].Trim('"')
        $st = if ($l.StartsWith('??')) { 'unversioned' } else { $l.Substring(0, 2).Trim() }
        $items += [pscustomobject]@{ Path = $rel; Status = $st; Changelist = ''; Full = $rel }
    }
}
# 작업본 루트에 바로 있는 버전관리 밖 파일(IDE 설정, 백업, 로그 등)은 제외
$items = @($items | Where-Object { !($_.Status -eq 'unversioned' -and $_.Path -notlike '*/*') })

# ---- 3. 판정 ----
$rows = @(); $bad = $false
foreach ($it in $items) {
    if ($it.Changelist -in $IgnoreChangelists) { continue }
    # 뒤쪽 일치: "user/web/*" , "UserController.java" 등
    $owners = @($claims | Where-Object { $p = $_.Patterns; @($p | Where-Object { $it.Path -like "*$_" }).Count -gt 0 } | ForEach-Object Id)
    $shared = @($SharedPatterns | Where-Object { $it.Path -like $_ }).Count -gt 0
    $flags = @()
    if ($owners.Count -eq 0) { $flags += '미등록' }
    if ($owners.Count -gt 1) { $flags += '겹침'; $bad = $true }
    if ($it.Changelist -and $owners.Count -ge 1 -and $it.Changelist -notin $owners) { $flags += 'changelist불일치'; $bad = $true }
    if ($shared) { $flags += '공용' }
    if (-not $flags) { $flags += 'OK' }
    $rows += [pscustomobject]@{ 판정 = ($flags -join ','); 상태 = $it.Status; 작업 = ($owners -join ','); changelist = $it.Changelist; 파일 = $it.Path }

    if ($Assign -and $vcs -eq 'svn' -and -not $it.Changelist -and $owners.Count -eq 1 -and $it.Status -ne 'unversioned') {
        svn changelist $owners[0] $it.Full | Out-Null
        Write-Host "  changelist 배정: $($owners[0]) <- $($it.Path)"
    }
}
} finally { Pop-Location }

Write-Host "=== {{PROJECT}} 충돌 점검 ($vcs, $(Get-Date -Format 'yyyy-MM-dd HH:mm')) ==="
Write-Host "진행/대기 작업: $(($claims | ForEach-Object Id) -join ', ')"
if ($rows.Count -eq 0) { Write-Host '수정된 파일 없음' }
else { $rows | Sort-Object 판정, 파일 | Format-Table -AutoSize | Out-String -Width 250 | Write-Host }
if ($bad) { Write-Host '!! 겹침 또는 changelist 불일치 있음'; exit 1 }
exit 0
