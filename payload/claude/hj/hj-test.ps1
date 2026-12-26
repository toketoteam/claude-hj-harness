# HJ 하네스 v2 자체 시험. 훅에 가상 요청만 넣어 보고, 실제 명령은 실행하지 않는다.
# 사용: pwsh -NoProfile -File <이 파일>   (실패가 있으면 종료 코드 1)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$guard = Join-Path $PSScriptRoot 'hj-guard.ps1'
$cfg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'hj-config.json') -Raw -Encoding utf8 | ConvertFrom-Json
$dev = $cfg.dev; $test = $cfg.test; $study = $cfg.study; $notes = $cfg.notes; $sp = $cfg.secretPrefix
$src = "$dev\src\hj-sample.html"
$fwd = $src.Replace('\', '/')
$bashPath = '/' + $dev.Substring(0, 1).ToLower() + $dev.Substring(2).Replace('\', '/') + '/hj-sample.txt'
$claude = Split-Path $PSScriptRoot -Parent
$other = 'C:\hj-other-project'
$db = 'mariadb.exe -h localhost sampledb -e'
$ask = @($cfg.askFiles)[0]

# 기대값 / 이름 / 모드 / 도구 / 값(편집=경로, 셸=명령) / cwd(선택)
$cases = @(
    , @('차단', 'auto: 개발 작업본 수정', 'auto', 'Edit', $src)
    , @('차단', 'default: 개발 작업본 수정', 'default', 'Edit', $src)
    , @('차단', '모드 정보 없음', '', 'Edit', $src)
    , @('차단', '슬래시 경로로 수정', 'auto', 'Write', $fwd)
    , @('차단', 'plan: 작업본 수정', 'plan', 'Edit', $src)
    , @('허용', 'DIRECT: 개발 작업본 수정', 'acceptEdits', 'Edit', $src)
    , @('허용', 'study 따라치기 파일', 'auto', 'Write', "$study\01_x\1_x_따라치기.java")
    , @('허용', '다른 프로젝트 파일', 'auto', 'Write', "$other\a.txt")
    , @('허용', 'plan 모드 계획 파일', 'plan', 'Write', "$claude\plans\a.md")
    , @('확인', '하네스 파일 수정', 'auto', 'Edit', $guard)
    , @('차단', 'svn commit', 'acceptEdits', 'PowerShell', 'svn commit -m "x"')
    , @('차단', 'svn update (옵션 앞)', 'auto', 'PowerShell', "svn --non-interactive update '$dev'")
    , @('허용', 'svn status', 'auto', 'PowerShell', "svn status '$dev'")
    , @('허용', 'svn changelist', 'auto', 'PowerShell', "svn changelist 260101-x '$src'")
    , @('차단', '작업본 git commit', 'acceptEdits', 'PowerShell', 'git commit -m "x"', $dev)
    , @('차단', '작업본 git push (-C)', 'auto', 'PowerShell', "git -C `"$dev`" push")
    , @('허용', '작업본 git status', 'auto', 'PowerShell', 'git status', $dev)
    , @('허용', '다른 폴더 git commit', 'auto', 'PowerShell', 'git commit -m "x"', $other)
    , @('허용', '충돌 점검 -Assign', 'auto', 'PowerShell', "pwsh -File '$study\_claude\check-conflicts.ps1' -Assign")
    , @('차단', '작업본 빌드', 'acceptEdits', 'PowerShell', 'mvn clean package', $dev)
    , @('차단', '작업본 패키지 설치', 'acceptEdits', 'PowerShell', 'npm install', $dev)
    , @('허용', '작업본과 무관한 빌드', 'auto', 'PowerShell', 'mvn -v', $other)
    , @('허용', 'DB SELECT', 'auto', 'PowerShell', "$db `"SELECT * FROM menu`"")
    , @('허용', 'DB SELECT 부등호', 'auto', 'PowerShell', "$db `"SELECT * FROM t WHERE id > 5 AND updated_at < now()`"")
    , @('허용', 'DB 부등호 (작업본 cwd)', 'auto', 'PowerShell', "$db `"SELECT * FROM t WHERE id > 5`"", $dev)
    , @('허용', 'DB SHOW CREATE TABLE', 'auto', 'PowerShell', "$db `"SHOW CREATE TABLE menu`"")
    , @('차단', 'DB UPDATE', 'acceptEdits', 'PowerShell', "$db `"UPDATE menu SET is_active=0`"")
    , @('차단', 'DB DELETE (두 번째 문장)', 'auto', 'PowerShell', "$db `"SELECT 1; delete from menu`"")
    , @('차단', 'DB 없는 SQL 파일 실행', 'auto', 'PowerShell', "$db `"source C:/hj-none/none.sql`"")
    , @('차단', 'Set-Content 로 작업본 쓰기', 'auto', 'PowerShell', "Set-Content -Path '$src' -Value x")
    , @('차단', '변수로 작업본 쓰기', 'auto', 'PowerShell', "`$p='$src'; 'x' | Out-File `$p")
    , @('차단', '작업본 cwd 상대경로 쓰기', 'auto', 'PowerShell', "'x' > a.txt", $dev)
    , @('차단', '.NET 으로 작업본 쓰기', 'auto', 'PowerShell', "[IO.File]::WriteAllText('$src','x')")
    , @('차단', '작업본 파일 파이프 삭제', 'auto', 'PowerShell', "Get-ChildItem '$dev' | Remove-Item")
    , @('차단', 'Bash 로 작업본 쓰기', 'auto', 'Bash', "echo x > '$fwd'")
    , @('차단', 'Bash /c/ 식 경로 삭제', 'auto', 'Bash', "rm '$bashPath'")
    , @('허용', 'DIRECT: 셸로 작업본 쓰기', 'acceptEdits', 'PowerShell', "Set-Content -Path '$src' -Value x")
    , @('허용', '작업본 -> study 백업', 'auto', 'PowerShell', "Copy-Item '$src' -Destination '$study\01_x\_원본백업'")
    , @('허용', '작업본 -> study 백업(변수)', 'auto', 'PowerShell', "`$s='$src'; `$d='$study\01_x'; Copy-Item `$s `$d -Force")
    , @('허용', '작업본 읽기', 'auto', 'PowerShell', "Get-Content '$src' 2>`$null | Select-String 'a > b'")
    , @('허용', '작업본과 무관한 쓰기', 'auto', 'PowerShell', 'Remove-Item .\a.txt', $other)
    , @('허용', '작업공간 스크립트', 'auto', 'PowerShell', "pwsh -NoProfile -File `"$PSScriptRoot\hj-workspace.ps1`" -Action New -Task 01_x -Files `"$src`"")
)
$skipped = @()
if ($ask) {
    $cases += , @('확인', "DIRECT: 민감파일 수정 ($ask)", 'acceptEdits', 'Edit', "$dev\$ask")
    $cases += , @('확인', "DIRECT: 셸로 민감파일 쓰기 ($ask)", 'acceptEdits', 'PowerShell', "Set-Content -Path '$dev\$ask' -Value x")
} else { $skipped += '민감파일 확인창 (askFiles 비어 있음)' }
if ($test) {
    $cases += , @('차단', 'DIRECT: 테스트 작업본 수정', 'acceptEdits', 'Edit', "$test\a.txt")
    $cases += , @('차단', '테스트 작업본으로 복사', 'acceptEdits', 'PowerShell', "Copy-Item '$src' '$test\a.html'")
} else { $skipped += '테스트 작업본 보호 (경로 미설정)' }
if ($notes) { $cases += , @('허용', 'task 메모 쓰기', 'auto', 'Edit', "$notes\x.txt") } else { $skipped += 'task 메모 쓰기 (폴더 미설정)' }
if ($sp) {
    $cases += , @('차단', '접속값 echo', 'auto', 'PowerShell', "echo `$env:${sp}DB_PASS")
    $cases += , @('차단', '접속값 단독 출력', 'auto', 'PowerShell', "`$env:${sp}DB_PASS")
    $cases += , @('차단', '환경변수 전체 출력', 'auto', 'PowerShell', 'Get-ChildItem env:')
    $cases += , @('허용', '접속값을 넘겨 DB 조회', 'auto', 'PowerShell', "`$env:MYSQL_PWD=`$env:${sp}DB_PASS`n$db `"SELECT 1`"")
} else { $skipped += '접속값 출력 차단 (환경변수 앞글자 미설정)' }

$tmp = Join-Path ([IO.Path]::GetTempPath()) ('hj-test-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($tmp)
$fail = 0
try {
    # PC 에 부담이 없도록 최대 6개씩 동시 실행
    $limit = [Math]::Max(2, [Math]::Min(6, [int]([Environment]::ProcessorCount / 2)))
    $results = @(0..($cases.Count - 1) | ForEach-Object -ThrottleLimit $limit -Parallel {
        $n = $_; $c = ($using:cases)[$n]; $b = Join-Path $using:tmp "$n"; $guard = $using:guard
        $ti = if ($c[3] -in 'Edit', 'Write') { @{ file_path = $c[4] } } else { @{ command = $c[4] } }
        $o = @{ session_id = 'hj-test'; hook_event_name = 'PreToolUse'; tool_name = $c[3]; tool_input = $ti; cwd = $(if ($c.Count -gt 5) { $c[5] } else { $using:study }) }
        if ($c[2]) { $o.permission_mode = $c[2] }
        [IO.File]::WriteAllText("$b.in", ($o | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
        $p = Start-Process pwsh -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$guard`"") -RedirectStandardInput "$b.in" -RedirectStandardError "$b.err" -RedirectStandardOutput "$b.out" -NoNewWindow -Wait -PassThru
        $out = Get-Content "$b.out" -Raw
        $got = if ($p.ExitCode -eq 2) { '차단' } elseif ($p.ExitCode -ne 0) { "오류$($p.ExitCode)" } elseif ($out -match '"ask"') { '확인' } else { '허용' }
        [pscustomobject]@{ n = $n; want = $c[0]; got = $got; name = $c[1]; err = (Get-Content "$b.err" -Raw) }
    })
    if ($results.Count -ne $cases.Count) { "실패  실행된 시험 수가 다름: $($results.Count)/$($cases.Count)"; $fail++ }
    foreach ($r in $results | Sort-Object n) {
        $ok = $r.got -eq $r.want
        if (!$ok) { $fail++ }
        '{0}  {1}  {2}' -f $(if ($ok) { '통과' } else { "실패(기대 $($r.want))" }), $r.got, $r.name
        if (!$ok) { $r.err }
    }
} finally { foreach ($f in [IO.Directory]::GetFiles($tmp)) { [IO.File]::Delete($f) }; [IO.Directory]::Delete($tmp) }

foreach ($x in $skipped) { "건너뜀  $x" }
$sjPath = Join-Path $claude 'settings.json'
$sj = if (Test-Path -LiteralPath $sjPath) { Get-Content -LiteralPath $sjPath -Raw -Encoding utf8 } else { '' }
if ($sj -notmatch 'hj-guard\.ps1') { '실패  settings.json 에 hj-guard 훅이 연결되지 않음'; $fail++ } else { '통과  settings.json 훅 연결' }
"결과: $($cases.Count + 1)개 중 실패 $fail 개, 건너뜀 $($skipped.Count) 개"
if ($fail) { exit 1 }
