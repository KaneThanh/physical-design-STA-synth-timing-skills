# Cai 3 skill STA / synthesis / layout vao thu muc skill ca nhan cua Claude Code
# (%USERPROFILE%\.claude\skills), dung chung cho moi du an.
# Chay trong PowerShell:  powershell -ExecutionPolicy Bypass -File .\install_skills.ps1

$src = Split-Path -Parent $MyInvocation.MyCommand.Path
$dst = Join-Path $env:USERPROFILE ".claude\skills"
$skills = @("sta-timing-constraints", "synthesis-timing-optimization", "physical-design-timing-closure")

New-Item -ItemType Directory -Force -Path $dst | Out-Null
foreach ($s in $skills) {
    $target = Join-Path $dst $s
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item -Force (Join-Path $src "$s\SKILL.md") (Join-Path $target "SKILL.md")
    Write-Host "Da cai: $target\SKILL.md"
}
Write-Host "Xong. Mo phien Claude Code moi de skill duoc nap."
