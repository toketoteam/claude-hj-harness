# ClaudeHarness v2 설치 프로그램 (pwsh 7.2+). 보통은 01~07 실행 파일로 부른다.
# 설치 위치: 사용자 Claude 폴더(.claude) 와 <study 폴더>\_claude. 프로젝트 작업본 안에는 아무것도 만들지 않는다.
param(
    [ValidateSet('Check', 'Install', 'Update', 'Verify', 'Restore', 'Remove')][string]$Action = 'Check',
    [switch]$Trial,
    [string]$ClaudeHome,     # 기본: CLAUDE_CONFIG_DIR 환경변수, 없으면 %USERPROFILE%\.claude
    [string]$Answers,        # 무인 설치용 입력값 JSON 파일 (project, dev, study, test, notes, secretPrefix)
    [switch]$Yes             # YES 확인 생략
)
$ErrorActionPreference = 'Stop'
$utf8 = [Text.UTF8Encoding]::new($false)
$utf8Bom = [Text.UTF8Encoding]::new($true)
[Console]::OutputEncoding = $utf8
$payload = Join-Path $PSScriptRoot 'payload'
$version = '2.0'
$defaultAsk = @('SecurityConfig.java', 'logback-spring.xml', 'pom.xml')

function Get-Digest($path) { if (Test-Path -LiteralPath $path -PathType Leaf) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash } else { '-' } }
function Copy-To($from, $to) { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to)); [IO.File]::Copy($from, $to, $true) }
function Test-Under($p, $dir) {
    if (!$p -or !$dir) { return $false }
    ($p.TrimEnd('\') + '\').StartsWith($dir.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}
function Test-InsideRepo($p) {
    # 가장 가까운 존재하는 상위 폴더부터 .svn / .git 을 찾는다
    $d = $p
    while ($d -and !(Test-Path -LiteralPath $d)) { $d = Split-Path $d -Parent }
    for ($i = if ($d) { Get-Item -LiteralPath $d -Force } else { $null }; $i; $i = $i.Parent) {
        foreach ($m in '.svn', '.git') { if (Test-Path -LiteralPath (Join-Path $i.FullName $m)) { return $true } }
    }
    $false
}
function Read-Value($label, [switch]$Optional) {
    $v = (Read-Host $label).Trim().Trim('"')
    if (!$v -and !$Optional) { throw "$label 값이 필요합니다" }
    $v
}
function Format-Path($p) { if ($p) { [IO.Path]::GetFullPath($p).TrimEnd('\') } else { '' } }

# ---------- 1. 위치 ----------
if ($Trial) {
    $t = Join-Path $PSScriptRoot 'test-user'
    $ClaudeHome = Join-Path $t 'home\.claude'
    foreach ($d in 'project\src\main\resources', 'study', 'test-copy', 'notes') { [void][IO.Directory]::CreateDirectory((Join-Path $t $d)) }
    $f = Join-Path $t 'project\src\main\resources\sample.html'
    if (!(Test-Path -LiteralPath $f)) { [IO.File]::WriteAllText($f, "<h2>샘플 목록</h2>`r`n<input type=`"text`" name=`"searchKeyword`" />`r`n", $utf8) }
    Write-Host "[시험 모드] 가상 사용자 폴더 $t (실제 .claude 는 건드리지 않음)"
}
if (!$ClaudeHome) { $ClaudeHome = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $env:USERPROFILE '.claude' } }
$claude = Format-Path $ClaudeHome
$hjDir = Join-Path $claude 'hj'
$cfgPath = Join-Path $hjDir 'hj-config.json'
$stateDir = Join-Path $hjDir 'state'
$recordPath = Join-Path $stateDir 'installed.json'
$settingsPath = Join-Path $claude 'settings.json'
$claudeMdPath = Join-Path $claude 'CLAUDE.md'
$guardPath = Join-Path $hjDir 'hj-guard.ps1'
Write-Host "ClaudeHarness v$version  /  Claude 폴더 $claude"
foreach ($c in 'claude', 'code', 'svn', 'git') {
    $found = [bool](Get-Command $c -ErrorAction Ignore)
    $note = @{ claude = '필수'; code = 'VS Code 비교 창'; svn = 'SVN 작업본 점검'; git = 'git 작업본 점검' }[$c]
    Write-Host ("  {0,-7}{1}  ({2})" -f $c, $(if ($found) { '있음' } else { '없음' }), $note)
}

# ---------- 2. 설정 ----------
$cfg = $null
if (Test-Path -LiteralPath $cfgPath) {
    $cfg = Get-Content -LiteralPath $cfgPath -Raw -Encoding utf8 | ConvertFrom-Json
    if (!$cfg.version) {
        Write-Host ''
        Write-Host '이 Claude 폴더에는 v2 이전에 직접 맞춘 하네스가 이미 설치돼 있습니다 (hj-config.json 형식이 다름).' -ForegroundColor Yellow
        Write-Host '아무것도 바꾸지 않았습니다. 전환 방법은 README 의 "7. 이미 하네스가 있는 PC" 를 보세요.'
        exit 1
    }
    Write-Host "기존 설정을 사용합니다: $cfgPath"
} elseif ($Action -in 'Install', 'Update') {
    if ($Trial) {
        $cfg = [pscustomobject]@{ project = 'sample-project'; dev = "$t\project"; study = "$t\study"; test = "$t\test-copy"; notes = "$t\notes"; secretPrefix = 'APP_' }
    } elseif ($Answers) {
        $cfg = Get-Content -LiteralPath $Answers -Raw -Encoding utf8 | ConvertFrom-Json
    } else {
        Write-Host ''
        Write-Host '설치할 값을 입력합니다. 경로는 절대경로로 입력하세요. (선택) 항목은 Enter 로 건너뜁니다.'
        $cfg = [pscustomobject]@{
            project      = Read-Value '프로젝트 이름 (예: my-project)'
            dev          = Read-Value '개발 작업본 경로 (Claude 가 수정하는 프로젝트 폴더)'
            study        = Read-Value 'study 폴더 경로 (따라치기 파일과 문서를 둘 곳, 작업본 밖. 없으면 만듦)'
            test         = Read-Value '(선택) 조회만 할 테스트 작업본 경로' -Optional
            notes        = Read-Value '(선택) task 메모 폴더 경로' -Optional
            secretPrefix = Read-Value '(선택) 출력을 막을 접속값 환경변수 앞글자 (예: APP_)' -Optional
        }
    }
} else {
    if ($Action -eq 'Check') { Write-Host '아직 설치되지 않았습니다. 02_Install 로 설치합니다.'; exit 0 }
    throw "설치 기록이 없습니다: $cfgPath"
}

$cfg = [pscustomobject]@{
    version      = $version
    project      = ([string]$cfg.project).Trim()
    dev          = Format-Path $cfg.dev
    study        = Format-Path $cfg.study
    test         = Format-Path $cfg.test
    notes        = Format-Path $cfg.notes
    secretPrefix = ([string]$cfg.secretPrefix).Trim()
    askFiles     = @(if ($null -ne $cfg.askFiles) { $cfg.askFiles } else { $defaultAsk })
}
# 값 검사: 문서와 스크립트에 그대로 들어가므로 따옴표·중괄호 등은 받지 않는다
if ($cfg.project -notmatch '^[\w가-힣][\w가-힣 .-]{0,40}$') { throw "프로젝트 이름은 한글·영문·숫자·공백·.-_ 만 씁니다: $($cfg.project)" }
foreach ($k in 'dev', 'study', 'test', 'notes') {
    $p = $cfg.$k
    if (!$p) { continue }
    if ($p -notmatch '^[A-Za-z]:\\[^\\]' -or $p -match '[''"{}$`%;]') { throw "$k 경로는 드라이브 루트가 아닌 절대경로여야 하고 따옴표·중괄호·$·%·; 를 쓸 수 없습니다: $p" }
}
if (!(Test-Path -LiteralPath $cfg.dev -PathType Container)) { throw "개발 작업본이 없습니다: $($cfg.dev)" }
if ($cfg.test -and !(Test-Path -LiteralPath $cfg.test -PathType Container)) { throw "테스트 작업본이 없습니다: $($cfg.test)" }
if ($cfg.notes -and !(Test-Path -LiteralPath $cfg.notes -PathType Container)) { throw "task 메모 폴더가 없습니다: $($cfg.notes)" }
if ($cfg.test -and ((Test-Under $cfg.test $cfg.dev) -or (Test-Under $cfg.dev $cfg.test))) { throw '테스트 작업본과 개발 작업본은 서로 겹치지 않아야 합니다' }
foreach ($w in @($cfg.dev, $cfg.test) | Where-Object { $_ }) {
    if ((Test-Under $cfg.study $w) -or (Test-Under $w $cfg.study)) { throw "study 폴더는 작업본과 겹치지 않는 별도 폴더여야 합니다: $($cfg.study)" }
    if (Test-Under $claude $w) { throw "Claude 폴더가 작업본 안에 있습니다: $claude" }
}
if (Test-InsideRepo $cfg.study) { throw "study 폴더가 SVN/git 작업본 안에 있습니다. 팀 저장소에 올라가지 않는 곳을 고르세요: $($cfg.study)" }
if ($cfg.secretPrefix -and $cfg.secretPrefix -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,20}$') { throw "접속값 앞글자는 영문·숫자·_ 만 씁니다: $($cfg.secretPrefix)" }

Write-Host ''
Write-Host "프로젝트      $($cfg.project)"
Write-Host "개발 작업본   $($cfg.dev)"
Write-Host "study 폴더    $($cfg.study)"
Write-Host "테스트 작업본 $(if ($cfg.test) { $cfg.test } else { '(없음)' })"
Write-Host "task 메모     $(if ($cfg.notes) { $cfg.notes } else { '(없음)' })"
Write-Host "접속값 앞글자 $(if ($cfg.secretPrefix) { $cfg.secretPrefix } else { '(없음)' })"
Write-Host ''

# ---------- 3. 파일 만들기 (임시 폴더에서 자리표시 채우기) ----------
$tokens = @{ PROJECT = $cfg.project; DEV = $cfg.dev; STUDY = $cfg.study; TEST = $cfg.test; NOTES = $cfg.notes; SECRET = $cfg.secretPrefix; CLAUDE = $claude }
function Format-Template([string]$text) {
    $text = $text.Replace("`r`n", "`n")
    $text = [regex]::Replace($text, '(?ms)^\{\{([#^])(\w+)\}\}\n(.*?)^\{\{/\2\}\}\n', {
            param($m)
            $has = [bool]$tokens[$m.Groups[2].Value]
            if (($m.Groups[1].Value -eq '#') -eq $has) { $m.Groups[3].Value } else { '' }
        })
    foreach ($k in $tokens.Keys) { $text = $text.Replace("{{$k}}", [string]$tokens[$k]) }
    if ($text -match '\{\{[#^/]?\w+\}\}') { throw "채우지 못한 자리표시가 있습니다: $($Matches[0])" }
    $text
}
$stage = Join-Path ([IO.Path]::GetTempPath()) ('hj-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($stage)
try {
    $items = @()
    foreach ($part in 'claude', 'docs') {
        $srcRoot = Join-Path $payload $part
        $destRoot = if ($part -eq 'claude') { $claude } else { Join-Path $cfg.study '_claude' }
        foreach ($fi in Get-ChildItem -LiteralPath $srcRoot -Recurse -File) {
            $rel = $fi.FullName.Substring($srcRoot.Length + 1)
            $key = "$part\$rel"
            $staged = Join-Path $stage $key
            [void][IO.Directory]::CreateDirectory((Split-Path $staged))
            $text = Format-Template ([IO.File]::ReadAllText($fi.FullName))
            if ($fi.Extension -eq '.ps1') { [IO.File]::WriteAllText($staged, $text.Replace("`n", "`r`n"), $utf8Bom) }
            else { [IO.File]::WriteAllText($staged, $text, $utf8) }
            $items += [pscustomobject]@{ key = $key; src = $staged; dest = (Join-Path $destRoot $rel) }
        }
    }
    $block = (Format-Template ([IO.File]::ReadAllText((Join-Path $payload 'CLAUDE-block.md')))).TrimEnd("`n")

    # ---------- 4. 상태 판정 ----------
    $record = @{ files = @{}; settingsCreated = $false; claudeMdCreated = $false }
    if (Test-Path -LiteralPath $recordPath) {
        $r = Get-Content -LiteralPath $recordPath -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
        $record.files = $r.files ?? @{}; $record.settingsCreated = [bool]$r.settingsCreated; $record.claudeMdCreated = [bool]$r.claudeMdCreated
    }
    $rows = @()
    foreach ($it in ($items | Sort-Object key)) {
        $a = Get-Digest $it.dest; $b = $record.files[$it.key]; $n = Get-Digest $it.src
        $status = if ($a -eq '-') { 'NEW' } elseif ($a -eq $n) { 'OK' } elseif ($a -eq $b) { 'UPDATE' } else { 'KEEP' }
        $rows += [pscustomobject]@{ key = $it.key; src = $it.src; dest = $it.dest; status = $status; hash = $a; old = (Join-Path $stateDir "previous\$($it.key)") }
    }
    # 이전 버전에만 있던 파일 (설치 기록에는 있고 새 payload 에는 없음)
    $gone = @($record.files.Keys | Where-Object { $_ -notin $items.key })

    # settings.json: 훅 항목만 넣고 빼기 (나머지 설정은 그대로 둔다)
    $jsonOpt = [Text.Json.JsonSerializerOptions]::new()
    $jsonOpt.WriteIndented = $true
    $jsonOpt.Encoder = [Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
    $hookCmd = 'pwsh -NoProfile -ExecutionPolicy Bypass -File "' + $guardPath.Replace('\', '/') + '"'
    function Get-SettingsPlan([bool]$remove) {
        $exists = Test-Path -LiteralPath $settingsPath
        $before = if ($exists) { [IO.File]::ReadAllText($settingsPath) } else { '{}' }
        try { $root = [Text.Json.Nodes.JsonNode]::Parse($(if ($before.Trim()) { $before } else { '{}' })) }
        catch { return [pscustomobject]@{ status = 'ERROR'; text = $null; reason = "JSON 형식 오류(주석 포함 등): $($_.Exception.Message)" } }
        if ($root -isnot [Text.Json.Nodes.JsonObject]) { return [pscustomobject]@{ status = 'ERROR'; text = $null; reason = '최상위가 { } 객체가 아님' } }
        $orig = $root.ToJsonString($jsonOpt)
        $hooks = $root['hooks']
        if ($null -ne $hooks -and $hooks -isnot [Text.Json.Nodes.JsonObject]) { return [pscustomobject]@{ status = 'ERROR'; text = $null; reason = 'hooks 항목 형식이 다름' } }
        if ($null -eq $hooks) { $hooks = [Text.Json.Nodes.JsonObject]::new(); $root['hooks'] = $hooks }
        $pre = $hooks['PreToolUse']
        if ($null -ne $pre -and $pre -isnot [Text.Json.Nodes.JsonArray]) { return [pscustomobject]@{ status = 'ERROR'; text = $null; reason = 'hooks.PreToolUse 형식이 다름' } }
        if ($null -eq $pre) { $pre = [Text.Json.Nodes.JsonArray]::new(); $hooks['PreToolUse'] = $pre }
        # 기존 hj-guard 항목 제거
        for ($gi = $pre.Count - 1; $gi -ge 0; $gi--) {
            $g = $pre[$gi]
            # if 식으로 받으면 PowerShell 이 JSON 배열을 풀어 버리므로 직접 대입한다
            $inner = $null
            if ($g -is [Text.Json.Nodes.JsonObject]) { $inner = $g['hooks'] }
            if ($inner -isnot [Text.Json.Nodes.JsonArray]) { continue }
            for ($hi = $inner.Count - 1; $hi -ge 0; $hi--) {
                $h = $inner[$hi]
                if ($h -is [Text.Json.Nodes.JsonObject] -and [string]$h['command'] -match 'hj-guard\.ps1') { $inner.RemoveAt($hi) }
            }
            if ($inner.Count -eq 0) { $pre.RemoveAt($gi) }
        }
        if (!$remove) {
            $entry = [ordered]@{ matcher = 'Edit|Write|MultiEdit|NotebookEdit|Bash|PowerShell'; hooks = @([ordered]@{ type = 'command'; command = $hookCmd; timeout = 30 }) }
            $pre.Add([Text.Json.Nodes.JsonNode]::Parse(($entry | ConvertTo-Json -Depth 5 -Compress)))
        }
        if ($pre.Count -eq 0) { [void]$hooks.Remove('PreToolUse') }
        if ($hooks.Count -eq 0) { [void]$root.Remove('hooks') }
        $after = $root.ToJsonString($jsonOpt)
        $status = if (!$exists -and !$remove) { 'NEW' } elseif ($after -eq $orig) { 'OK' } else { 'UPDATE' }
        [pscustomobject]@{ status = $status; text = $after; empty = ($root.Count -eq 0); reason = '' }
    }

    # CLAUDE.md: HJ:BEGIN ~ HJ:END 구역만 넣고 빼기
    $blockRx = '(?s)(\r?\n)?<!-- HJ:BEGIN.*?<!-- HJ:END -->\r?\n?'
    function Get-ClaudeMdPlan([bool]$remove) {
        $exists = Test-Path -LiteralPath $claudeMdPath
        $before = ''
        if ($exists) {
            try { $before = [Text.UTF8Encoding]::new($false, $true).GetString([IO.File]::ReadAllBytes($claudeMdPath)).TrimStart([char]0xFEFF) }
            catch { return [pscustomobject]@{ status = 'ERROR'; text = $null; reason = 'UTF-8 이 아닌 파일' } }
        }
        $count = [regex]::Matches($before, '<!-- HJ:BEGIN').Count
        if ($count -gt 1 -or $count -ne [regex]::Matches($before, '<!-- HJ:END -->').Count) { return [pscustomobject]@{ status = 'ERROR'; text = $null; reason = 'HJ:BEGIN / HJ:END 표시가 짝이 맞지 않음' } }
        $nl = if ($before.Contains("`r`n")) { "`r`n" } else { "`n" }
        $rest = [regex]::Replace($before, $blockRx, '')
        $after = if ($remove) { $rest } else {
            $b = $block.Replace("`n", $nl) + $nl
            if ($rest.Trim()) { $rest.TrimEnd("`r", "`n") + $nl + $nl + $b } else { $b }
        }
        $status = if (!$exists -and !$remove) { 'NEW' } elseif ($after -eq $before) { 'OK' } else { 'UPDATE' }
        [pscustomobject]@{ status = $status; text = $after; empty = !$after.Trim(); reason = '' }
    }

    $remove = $Action -eq 'Remove'
    $sPlan = Get-SettingsPlan $remove
    $mPlan = Get-ClaudeMdPlan $remove
    foreach ($r in $rows) { Write-Host ("{0,-7}{1}" -f $r.status, $r.dest) }
    foreach ($g in $gone) { Write-Host ("{0,-7}{1}  (새 버전에 없는 파일)" -f 'OLD', $g) }
    Write-Host ("{0,-7}{1}  (hj-guard 훅 항목) {2}" -f $sPlan.status, $settingsPath, $sPlan.reason)
    Write-Host ("{0,-7}{1}  (HJ 구역) {2}" -f $mPlan.status, $claudeMdPath, $mPlan.reason)
    Write-Host ''
    Write-Host 'NEW=새로 만듦  OK=같음  UPDATE=새 버전으로 바꿈(직접 고치지 않은 파일)  KEEP=직접 고친 파일이라 그대로 둠'
    if ($Action -eq 'Check') { return }

    # ---------- 5. 검증 ----------
    if ($Action -eq 'Verify') {
        $bad = 0
        $new = @($rows | Where-Object status -eq 'NEW')
        if ($new) { Write-Host "실패: 설치되지 않은 파일 $($new.Count)개. 02_Install 을 실행하세요."; $bad++ }
        $upd = @($rows | Where-Object status -eq 'UPDATE')
        if ($upd) { Write-Host "알림: 새 버전으로 바꿀 파일 $($upd.Count)개. 03_Update 로 갱신할 수 있습니다." }
        $keep = @($rows | Where-Object status -eq 'KEEP')
        if ($keep) { Write-Host "알림: 직접 고친 파일 $($keep.Count)개는 그대로 둡니다 (정상)." }
        if ($sPlan.status -ne 'OK') { Write-Host "실패: settings.json 에 hj-guard 훅이 연결되지 않았습니다 ($($sPlan.status) $($sPlan.reason))."; $bad++ }
        if ($mPlan.status -ne 'OK') { Write-Host "실패: CLAUDE.md 의 HJ 구역이 없거나 다릅니다 ($($mPlan.status) $($mPlan.reason))."; $bad++ }
        if (!(Test-Path -LiteralPath $cfg.study -PathType Container)) { Write-Host "실패: study 폴더가 없습니다: $($cfg.study)"; $bad++ }
        $test = Join-Path $hjDir 'hj-test.ps1'
        if (Test-Path -LiteralPath $test) {
            Write-Host '훅 동작 시험 (가상 요청만 넣어 보고, 실제 명령은 실행하지 않음)'
            & pwsh -NoProfile -ExecutionPolicy Bypass -File $test
            if ($LASTEXITCODE) { Write-Host '실패: 훅 시험. 훅이 동작하지 않으면 보호 없이 실행됩니다.'; $bad++ }
        } else { Write-Host "실패: 시험 스크립트가 없습니다: $test"; $bad++ }
        if ($bad) { Write-Host "검증 실패 $bad 건"; exit 1 }
        Write-Host '검증 완료: 파일, 훅 연결, CLAUDE.md 안내, 훅 동작 모두 정상'
        Write-Host 'Claude Code 를 이미 켜 두었다면 새로 켜야 명령과 지침이 적용됩니다.'
        return
    }

    # ---------- 6. 설치 / 갱신 / 복원 / 제거 ----------
    if ($Action -in 'Install', 'Update', 'Remove') {
        foreach ($p in $sPlan, $mPlan) { if ($p.status -eq 'ERROR') { throw "$($p.reason). 파일을 고친 뒤 다시 실행하세요. 아무것도 바꾸지 않았습니다." } }
    }
    if (!$Trial -and !$Yes -and (Read-Host "$Action 을 진행하려면 YES 입력") -cne 'YES') { Write-Host '취소했습니다.'; return }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    function Save-Backup($path) {
        if (Test-Path -LiteralPath $path) { Copy-To $path (Join-Path $stateDir "backup\$(Split-Path $path -Leaf).$stamp") }
    }
    foreach ($r in $rows) {
        if ($r.status -eq 'KEEP') { continue }
        if ((Get-Digest $r.dest) -ne $r.hash) { throw "실행 중 파일 변경 감지: $($r.dest)" }
        if ($Action -in 'Install', 'Update' -and $r.status -eq 'NEW') {
            Copy-To $r.src $r.dest; $record.files[$r.key] = Get-Digest $r.dest
        } elseif ($Action -in 'Install', 'Update' -and $r.status -eq 'OK') {
            $record.files[$r.key] = $r.hash
        } elseif ($Action -eq 'Update' -and $r.status -eq 'UPDATE') {
            Copy-To $r.dest $r.old; Copy-To $r.src $r.dest; $record.files[$r.key] = Get-Digest $r.dest
        } elseif ($Action -eq 'Restore' -and $r.status -ne 'NEW' -and (Test-Path -LiteralPath $r.old)) {
            Copy-To $r.old $r.dest; [IO.File]::Delete($r.old); $record.files[$r.key] = Get-Digest $r.dest
        } elseif ($Action -eq 'Remove' -and $r.status -ne 'NEW') {
            [IO.File]::Delete($r.dest); $record.files.Remove($r.key)
        } else { continue }
        Write-Host "$Action  $($r.dest)"
    }
    if ($Action -eq 'Remove') {
        foreach ($k in $gone) {
            $dest = if ($k.StartsWith('claude\')) { Join-Path $claude $k.Substring(7) } else { Join-Path (Join-Path $cfg.study '_claude') $k.Substring(5) }
            if ((Get-Digest $dest) -eq $record.files[$k]) { [IO.File]::Delete($dest); Write-Host "Remove  $dest" }
            $record.files.Remove($k)
        }
    }

    if ($Action -in 'Install', 'Update' -and $sPlan.status -ne 'OK') {
        Save-Backup $settingsPath
        if ($sPlan.status -eq 'NEW') { $record.settingsCreated = $true }
        [IO.File]::WriteAllText($settingsPath, $sPlan.text + "`n", $utf8); Write-Host "$Action  $settingsPath (hj-guard 훅)"
    }
    if ($Action -in 'Install', 'Update' -and $mPlan.status -ne 'OK') {
        Save-Backup $claudeMdPath
        if ($mPlan.status -eq 'NEW') { $record.claudeMdCreated = $true }
        [IO.File]::WriteAllText($claudeMdPath, $mPlan.text, $utf8); Write-Host "$Action  $claudeMdPath (HJ 구역)"
    }
    if ($remove) {
        if ($sPlan.status -eq 'UPDATE') {
            Save-Backup $settingsPath
            if ($sPlan.empty -and $record.settingsCreated) { [IO.File]::Delete($settingsPath) } else { [IO.File]::WriteAllText($settingsPath, $sPlan.text + "`n", $utf8) }
            Write-Host "Remove  $settingsPath (hj-guard 훅)"
        }
        if ($mPlan.status -eq 'UPDATE') {
            Save-Backup $claudeMdPath
            if ($mPlan.empty -and $record.claudeMdCreated) { [IO.File]::Delete($claudeMdPath) } else { [IO.File]::WriteAllText($claudeMdPath, $mPlan.text, $utf8) }
            Write-Host "Remove  $claudeMdPath (HJ 구역)"
        }
        $left = @($rows | Where-Object status -eq 'KEEP')
        if ($left) {
            Write-Host "직접 고친 파일 $($left.Count)개는 남겼습니다:"; $left | ForEach-Object { "  $($_.dest)" }
            [void][IO.Directory]::CreateDirectory($stateDir)
            [IO.File]::WriteAllText($recordPath, ([ordered]@{ files = $record.files; settingsCreated = $false; claudeMdCreated = $false } | ConvertTo-Json -Depth 5), $utf8)
        } else {
            # 설정·기록·백업까지 지운다. study 의 task 폴더는 건드리지 않는다.
            if (Test-Path -LiteralPath $hjDir) { Remove-Item -LiteralPath $hjDir -Recurse -Force }
        }
        foreach ($d in @(Get-ChildItem -LiteralPath (Join-Path $claude 'skills') -Directory -Filter 'hj-*' -ErrorAction Ignore) + @(Get-Item -LiteralPath (Join-Path $cfg.study '_claude\_sessions'), (Join-Path $cfg.study '_claude') -ErrorAction Ignore)) {
            if (!(Get-ChildItem -LiteralPath $d.FullName -Force)) { Remove-Item -LiteralPath $d.FullName }
        }
        Write-Host '제거 완료. study 폴더의 task 폴더와 백업은 그대로입니다.'
        return
    }

    # 설정과 설치 기록 저장
    [void][IO.Directory]::CreateDirectory($stateDir)
    if (!(Test-Path -LiteralPath $cfgPath)) { [IO.File]::WriteAllText($cfgPath, ($cfg | ConvertTo-Json -Depth 5), $utf8); Write-Host "$Action  $cfgPath" }
    [IO.File]::WriteAllText($recordPath, ([ordered]@{ version = $version; files = $record.files; settingsCreated = $record.settingsCreated; claudeMdCreated = $record.claudeMdCreated } | ConvertTo-Json -Depth 5), $utf8)
    $keepRows = @($rows | Where-Object status -eq 'KEEP')
    if ($keepRows -and $Action -ne 'Restore') { Write-Host "직접 고친 파일 $($keepRows.Count)개는 바꾸지 않았습니다." }
    if ($gone) { Write-Host "새 버전에 없는 이전 파일 $($gone.Count)개는 남겨 두었습니다 (06_Remove 때 정리)." }
    Write-Host '완료. 이어서 04_Verify 를 실행하세요.'
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
