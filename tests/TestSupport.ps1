$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$script:Utf8 = New-Object Text.UTF8Encoding $false
$script:failed = 0
function Fail { param([string]$Message, [int]$Code = 2); throw $Message }
function Check([string]$Name, [bool]$Ok, [string]$Detail) {
    if ($Ok) { Write-Output "OK  $Name" }
    else { $script:failed++; Write-Output "FAIL $Name $Detail" }
}
function Rejects([scriptblock]$Body) { try { $null = & $Body; return $false } catch { return $true } }
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'scripts\Maestro.Core.ps1'), [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw ($errors -join "`n") }
foreach ($statement in $ast.EndBlock.Statements) {
    if ($statement -is [Management.Automation.Language.FunctionDefinitionAst] -and $statement.Name -ne 'Fail') { Invoke-Expression $statement.Extent.Text }
}
foreach ($module in @('Cli', 'Runtime', 'Attachments', 'Capabilities', 'Subagents', 'Implement', 'Tui', 'TuiApp', 'TuiViews', 'Menu')) { . (Join-Path $Root "scripts\Maestro.$module.ps1") }
function New-TestDirectory {
    $path = Join-Path $env:TEMP ('maestro-test-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    return [IO.Path]::GetFullPath($path)
}
function Remove-TestDirectory([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path)
    if ((Split-Path -Parent $full) -ne [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -or (Split-Path -Leaf $full) -notmatch '^maestro-test-[0-9a-f]{32}$') { throw 'Cleanup fuera de fixture.' }
    Remove-Item -LiteralPath $full -Recurse -Force
}
function Complete-Tests {
    if ($script:failed) { Write-Output "FAILED $script:failed"; exit 1 }
    Write-Output 'ALL OK'; exit 0
}
