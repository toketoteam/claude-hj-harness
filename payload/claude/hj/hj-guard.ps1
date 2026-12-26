# HJ 하네스 v2 PreToolUse 훅 (pwsh 7)
# 종료 코드 2 = 차단(사유는 stderr로 Claude에게 전달), 0 = 허용. 확인창은 JSON 'ask'.
# 검사 대상: 개발/테스트 작업본, SVN·git 변경, DB 변경, 접속값 출력, 하네스 파일. 그 밖의 폴더는 건드리지 않는다.
# 경로는 같은 폴더의 hj-config.json 에서 읽는다.
$ErrorActionPreference = 'Stop'
$utf = [Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $utf
[Console]::OutputEncoding = $utf

function Stop-Tool($msg) {
    [Console]::Error.WriteLine("[HJ 하네스] $msg 우회하지 말고 사용자에게 알리세요.")
    exit 2
}
function Request-Confirm($msg) {
    @{ hookSpecificOutput = @{ hookEventName = 'PreToolUse'; permissionDecision = 'ask'; permissionDecisionReason = "[HJ 하네스] $msg" } } |
        ConvertTo-Json -Compress -Depth 4 | Write-Output
    exit 0
}
function Test-Under($p, $dir) {
    if (!$dir) { return $false }
    ($p.TrimEnd('\') + '\').StartsWith($dir.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}

try {
    $in = [Console]::In.ReadToEnd() | ConvertFrom-Json -AsHashtable
    $cfg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'hj-config.json') -Raw -Encoding utf8 | ConvertFrom-Json
    $dev = [string]$cfg.dev; $test = [string]$cfg.test
    if ($dev -notmatch '^[A-Za-z]:\\[^\\]') { throw 'dev 경로가 올바르지 않음' }
} catch {
    Stop-Tool "훅 입력 또는 hj-config.json 을 읽지 못해 안전을 위해 차단했습니다. ($($_.Exception.Message))"
}

$mode = [string]$in['permission_mode']
$tool = [string]$in['tool_name']
$ti = $in['tool_input']
$cwd = [string]$in['cwd']
if (!$cwd) { $cwd = (Get-Location).Path }
$direct = $mode -eq 'acceptEdits'
$claudeDir = Split-Path $PSScriptRoot -Parent
$needDirect = "원본은 DIRECT(accept edits) 모드에서만 수정합니다. 따라치기 파일이나 candidate 로 주거나, 직접 반영이 필요하면 사용자에게 Shift+Tab 전환을 요청하세요."

# ---------- 파일 편집 도구 ----------
if ($tool -in 'Edit', 'Write', 'MultiEdit', 'NotebookEdit') {
    $p = [string]($ti['file_path'] ?? $ti['notebook_path'])
    if (!$p) { exit 0 }
    if (![IO.Path]::IsPathRooted($p)) { $p = Join-Path $cwd $p }
    $p = [IO.Path]::GetFullPath($p)
    if (Test-Under $p $test) { Stop-Tool "테스트 작업본은 조회만 합니다: $p" }
    if (Test-Under $p $dev) {
        if (!$direct) { Stop-Tool "$needDirect ($p)" }
        if ((Split-Path $p -Leaf) -in $cfg.askFiles) { Request-Confirm "민감 설정파일 수정입니다: $p" }
        exit 0
    }
    if ((Test-Under $p $PSScriptRoot) -or $p -in (Join-Path $claudeDir 'settings.json'), (Join-Path $claudeDir 'settings.local.json')) {
        Request-Confirm "하네스 보호 설정을 바꾸려고 합니다: $p"
    }
    exit 0
}
if ($tool -notin 'Bash', 'PowerShell') { exit 0 }

# ---------- 셸 도구 ----------
$c = [string]$ti['command']
if (!$c) { exit 0 }

# 텍스트에 작업본 경로가 있는지 (/ 와 \ , git bash 의 /d/ 표기 모두)
function Test-Mention($text, $dir) {
    if (!$dir) { return $false }
    $n = $text.Replace('/', '\') -replace '\\{2,}', '\'
    $alt = '\' + $dir.Substring(0, 1) + $dir.Substring(2)
    foreach ($d in $dir, $alt) {
        if ($n -match ('(?i)' + [regex]::Escape($d) + '(?![\w.-])')) { return $true }
    }
    $false
}
$inDev = Test-Under $cwd $dev; $inTest = Test-Under $cwd $test
$hitDev = $inDev -or (Test-Mention $c $dev)
$hitTest = $inTest -or (Test-Mention $c $test)

# 1) SVN 변경 (changelist, add, status, info, log, diff 는 허용)
$svn = '(?i)\bsvn(\.exe)?["'']?\s+(-\S+\s+)*(commit|ci|update|up|revert|switch|sw|merge|delete|del|remove|rm|move|mv|rename|ren|copy|cp|import|mkdir|lock|unlock|propset|pset|propdel|pdel|propedit|pedit|cleanup|relocate|resolve|resolved|patch)\b'
if ($c -match $svn) { Stop-Tool "SVN 변경은 사용자가 직접 합니다: $($Matches[0].Trim())." }

# 1-2) 작업본에서의 git 변경 (status, log, diff, add 는 허용)
$git = '(?i)\bgit(\.exe)?["'']?\s+(-[Cc]\s+("[^"]*"|''[^'']*''|\S+)\s+|-\S+\s+)*(commit|push|pull|reset|clean|revert|checkout|switch|restore|merge|rebase|cherry-pick|am|apply|rm|mv|stash(?!\s+list))\b'
if (($hitDev -or $hitTest) -and $c -match $git) { Stop-Tool "작업본의 git 변경은 사용자가 직접 합니다: $($Matches[0].Trim())." }

# 2) 작업본에서의 빌드/서버 기동/패키지 설치
if (($hitDev -or $hitTest) -and $c -match '(?i)(^|[\s;&|("''\\/])(mvn|mvnw|gradle|gradlew|ant|catalina|startup)(\.cmd|\.bat|\.sh|\.exe)?["'']?(\s|$)') {
    Stop-Tool "작업본의 빌드와 서버 기동은 사용자 담당입니다: $($Matches[2])."
}
if (($hitDev -or $hitTest) -and $c -match '(?i)\b(npm|yarn|pnpm)(\.cmd)?\s+(install|i|add|ci|update|up)\b') {
    Stop-Tool "작업본의 패키지 설치는 사용자 담당입니다: $($Matches[0].Trim())."
}

# 3) DB 변경: mariadb/mysql 클라이언트를 부르는 명령의 변경 쿼리
$client = '(?i)(^|[\s;&|("''\\/])(mariadb|mysql)(\.exe)?["'']?(\s|$)'
$verbs = '(?im)(^|[;"''`(]|\*/)\s*(INSERT|UPDATE|DELETE|REPLACE(?!\s*\()|ALTER|DROP|TRUNCATE|CREATE|GRANT|REVOKE|RENAME|LOAD|CALL)\s'
if ($c -match $client) {
    $sqlMsg = 'DB 는 조회(SELECT)만 합니다. 변경은 DB_<내용>.sql 파일로 주고 사용자가 직접 실행합니다.'
    if ($c -match $verbs) { Stop-Tool "$sqlMsg (감지: $($Matches[2]))" }
    foreach ($m in [regex]::Matches($c, '(?i)[A-Z]:[\\/][^"''|<>;\r\n]+?\.sql')) {
        if (!(Test-Path -LiteralPath $m.Value)) { Stop-Tool "$sqlMsg 내용을 확인할 수 없는 SQL 파일입니다: $($m.Value)." }
        if ((Get-Content -LiteralPath $m.Value -Raw) -match $verbs) { Stop-Tool "$sqlMsg (감지: $($m.Value) 의 $($Matches[2]))" }
    }
    if ($c -match '(?i)\.sql\b' -and $c -notmatch '(?i)[A-Z]:[\\/][^"''|<>;\r\n]+?\.sql') { Stop-Tool "$sqlMsg SQL 파일은 절대경로로 적어야 내용을 확인할 수 있습니다." }
}

# 4) 접속값 출력 (hj-config.json 의 secretPrefix 가 있을 때만)
if ($cfg.secretPrefix) {
    $sp = [regex]::Escape([string]$cfg.secretPrefix)
    $secret = "접속값($($cfg.secretPrefix)*)은 화면이나 파일에 출력하지 않습니다."
    if ($c -match ('(?i)\b(echo|Write-Output|Write-Host|printenv)\b[^;|\r\n]*(\$env:|\$\{?env:|\$\{?|%)?' + $sp + '\w+')) { Stop-Tool $secret }
    if ($c -match ('(?im)(^|[;|{(]\s*)\$env:' + $sp + '\w+\s*($|[;|)])')) { Stop-Tool $secret }
    if ($c -match ('(?i)\b(Get-ChildItem|gci|ls|dir|Get-Item|gi)\s+(-Path\s+)?["'']?env:\\?(\*|' + $sp + '\S*)?["'']?\s*($|[;|)\r\n])')) { Stop-Tool "$secret 환경변수 전체 출력도 접속값이 섞여 나옵니다." }
}

# 5) 파일 쓰기
if ($tool -eq 'Bash') {
    $bare = $c -replace '"[^"]*"|''[^'']*''', '""'
    if ($bare -match '(?i)(^|[\s;&|(])(cp|mv|rm|tee|touch|mkdir|rmdir|truncate|dd|sed\s+-\S*i\S*)(\s|$)|(?<![0-9&>=-])>{1,2}(?!\s*(&\d|/dev/null))') {
        if ($hitTest) { Stop-Tool '테스트 작업본은 조회만 합니다. 작업본에서 다른 곳으로 복사하는 것이면 PowerShell 의 Copy-Item 을 쓰세요.' }
        if ($hitDev -and !$direct) { Stop-Tool "$needDirect 작업본에서 다른 곳으로 복사하는 것이면 PowerShell 의 Copy-Item 을 쓰세요." }
    }
    exit 0
}

$tok = $null; $err = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($c, [ref]$tok, [ref]$err)

# 문자열로 바로 대입된 변수는 값으로 바꿔 읽는다 ($dst = 'D:\...')
$vars = @{}
foreach ($a in $ast.FindAll({ $args[0] -is [Management.Automation.Language.AssignmentStatementAst] }, $true)) {
    if ($a.Left -is [Management.Automation.Language.VariableExpressionAst]) { $vars[$a.Left.VariablePath.UserPath] = $a.Right.Extent.Text }
}
function Expand-Vars($text) {
    foreach ($i in 1..4) {
        $before = $text
        foreach ($k in $vars.Keys) { $text = [regex]::Replace($text, '(?i)\$\{?' + [regex]::Escape($k) + '\}?(?![\w:])', { $vars[$k] }) }
        if ($text -eq $before -or $text.Length -gt 20000) { break }
    }
    $text
}
# 쓰기 대상 하나를 판정한다. 대상을 알 수 없고 명령에 작업본이 나오면 안전하게 막는다.
function Assert-Target($text) {
    $x = if ($text) { Expand-Vars $text } else { '' }
    $clean = $x.Trim().Trim('"', "'")
    $why = ''
    $toTest = Test-Mention $x $test; $toDev = Test-Mention $x $dev
    if (!$toTest -and !$toDev) {
        if ($clean -match '(?i)^\$null$|^nul$') { return }
        $hasRoot = $x -match '(?i)[A-Z]:[\\/]|\$env:|\$HOME\b|~[\\/]|\\\\\w'
        if ($hasRoot) { return }
        if ($hitTest) { $toTest = $true } elseif ($hitDev) { $toDev = $true } else { return }
        $why = ' (명령에 작업본 경로가 있는데 쓰는 위치를 알 수 없습니다. 쓰는 위치를 절대경로로 적으면 정확히 판정합니다)'
    }
    if ($toTest) { Stop-Tool "테스트 작업본은 조회만 합니다.$why" }
    if (!$direct) { Stop-Tool "$needDirect$why" }
    $leaf = Split-Path $clean -Leaf -ErrorAction Ignore
    if ($leaf -in $cfg.askFiles) { Request-Confirm "민감 설정파일 수정입니다: $clean" }
}

# 쓰기 명령: 이름 -> 대상 매개변수, 위치(번호). all = 모든 인자가 대상
$cmds = @{
    'set-content' = 'path', 0; 'sc' = 'path', 0; 'add-content' = 'path', 0; 'ac' = 'path', 0; 'clear-content' = 'path', 0; 'clc' = 'path', 0
    'out-file' = 'filepath', 0; 'tee-object' = 'filepath', 0; 'tee' = 'filepath', 0; 'export-csv' = 'path', 0; 'new-item' = 'path', 0; 'ni' = 'path', 0
    'mkdir' = 'path', 0; 'md' = 'path', 0; 'copy-item' = 'destination', 1; 'copy' = 'destination', 1; 'cp' = 'destination', 1; 'cpi' = 'destination', 1
    'expand-archive' = 'destinationpath', 1; 'xcopy' = '', 1; 'robocopy' = '', 1
    'move-item' = 'all', 0; 'move' = 'all', 0; 'mv' = 'all', 0; 'mi' = 'all', 0; 'rename-item' = 'all', 0; 'ren' = 'all', 0; 'rni' = 'all', 0
    'remove-item' = 'all', 0; 'rm' = 'all', 0; 'del' = 'all', 0; 'erase' = 'all', 0; 'rd' = 'all', 0; 'rmdir' = 'all', 0; 'ri' = 'all', 0
}
$switches = 'force', 'recurse', 'nonewline', 'append', 'notypeinformation', 'passthru', 'confirm', 'whatif', 'verbose', 'container', 'noclobber'
foreach ($cmd in $ast.FindAll({ $args[0] -is [Management.Automation.Language.CommandAst] }, $true)) {
    $name = [string]$cmd.GetCommandName()
    $name = ($name -split '[\\/]')[-1].ToLower() -replace '\.exe$', ''
    if ($name -in 'cmd', 'powershell', 'pwsh', 'bash') {
        if ($cmd.Extent.Text -match '(?i)\b(copy|move|del|erase|rd|rmdir|ren|xcopy|robocopy|Set-Content|Add-Content|Out-File|Copy-Item|Move-Item|Remove-Item|Rename-Item|New-Item|rm|cp|mv)\b' -and $cmd.Extent.Text -notmatch 'hj-workspace\.ps1') {
            if ($hitTest) { Stop-Tool '테스트 작업본은 조회만 합니다.' }
            if ($hitDev -and !$direct) { Stop-Tool $needDirect }
        }
        continue
    }
    if (!$cmds.ContainsKey($name)) { continue }
    $want, $pos = $cmds[$name]
    $named = @{}; $free = @(); $els = @($cmd.CommandElements | Select-Object -Skip 1)
    for ($i = 0; $i -lt $els.Count; $i++) {
        $e = $els[$i]
        if ($e -is [Management.Automation.Language.CommandParameterAst]) {
            $pn = $e.ParameterName.ToLower()
            if ($e.Argument) { $named[$pn] = $e.Argument.Extent.Text }
            elseif ($pn -notin $switches -and $i + 1 -lt $els.Count -and $els[$i + 1] -isnot [Management.Automation.Language.CommandParameterAst]) { $i++; $named[$pn] = $els[$i].Extent.Text }
        } else { $free += $e.Extent.Text }
    }
    if ($want -eq 'all') {
        $targets = @($free) + @(foreach ($k in $named.Keys) { if ($k -match '^(p|path|literalpath|lp|pspath|dest\w*)$') { $named[$k] } })
        # Rename-Item 의 새 이름처럼 경로가 아닌 값은 첫 대상으로 함께 판정
        if ($targets.Count) { Assert-Target ($targets -join ' ') } else { Assert-Target $null }
        continue
    }
    $t = $null
    foreach ($k in $named.Keys) {
        if (($want -and $k.Length -ge 2 -and $want.StartsWith($k)) -or ($want -in 'path', 'filepath' -and $k -in 'literalpath', 'lp', 'pspath')) { $t = $named[$k] }
    }
    if (!$t) {
        $idx = if ($pos -eq 1 -and ($named.Keys | Where-Object { $_ -in 'path', 'literalpath', 'lp' })) { 0 } else { $pos }
        if ($free.Count -gt $idx) { $t = $free[$idx] }
    }
    Assert-Target $t
}
# 리다이렉트(>)와 .NET 파일 쓰기. 따옴표 안의 부등호(SQL 등)는 해당하지 않는다.
foreach ($r in $ast.FindAll({ $args[0] -is [Management.Automation.Language.FileRedirectionAst] }, $true)) { Assert-Target $r.Location.Extent.Text }
foreach ($m in $ast.FindAll({ $args[0] -is [Management.Automation.Language.InvokeMemberExpressionAst] }, $true)) {
    if ($m.Expression.Extent.Text -notmatch '(?i)IO\.(File|Directory)\b') { continue }
    $mn = $m.Member.Extent.Text
    $ar = @($m.Arguments | Where-Object { $_ } | ForEach-Object { $_.Extent.Text })
    if ($mn -match '^(?i)(WriteAll|AppendAll|Delete|Create|OpenWrite|SetLastWrite)') { Assert-Target $ar[0] }
    elseif ($mn -match '^(?i)Copy$') { Assert-Target $ar[1] }
    elseif ($mn -match '^(?i)(Move|Replace)$') { Assert-Target ($ar -join ' ') }
}
exit 0
