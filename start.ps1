# 01~07 실행 파일이 부르는 시작 스크립트. Windows 기본 PowerShell 5.1 에서도 돌아가야 한다.
param([string]$Action = 'Check', [switch]$Trial)
$ver = 0
# 5.1 은 다른 프로그램에 넘기는 인자 안의 큰따옴표를 지우므로, 따옴표 없이 숫자로 받는다 (7.2 -> 702)
if (Get-Command pwsh -ErrorAction SilentlyContinue) { $ver = [int](& pwsh -NoProfile -Command '$PSVersionTable.PSVersion.Major*100+$PSVersionTable.PSVersion.Minor') }
if ($ver -lt 702) {
    Write-Host ''
    Write-Host 'PowerShell 7.2 이상이 필요합니다. 아무것도 바꾸지 않았습니다.' -ForegroundColor Yellow
    Write-Host '설치 방법: 명령 창에서  winget install Microsoft.PowerShell'
    Write-Host '설치 후 새 창에서 이 파일을 다시 실행하세요. (winget 을 쓸 수 없으면 회사의 프로그램 설치 절차를 따르세요)'
    exit 1
}
$main = Join-Path $PSScriptRoot 'Harness.ps1'
if ($Trial) { & pwsh -NoProfile -ExecutionPolicy Bypass -File $main -Action $Action -Trial }
else { & pwsh -NoProfile -ExecutionPolicy Bypass -File $main -Action $Action }
exit $LASTEXITCODE
