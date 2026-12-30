param(
    [ValidateSet('All', 'General', 'Function')]
    [string]$Suite = 'All'
)

& (Join-Path $PSScriptRoot 'run-maintainer-validation.ps1') -Suite $Suite -PesterOutput None
