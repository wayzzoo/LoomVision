param(
    [Parameter(Mandatory=$true)][string[]]$Photo,
    [string]$Output
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
if (!('LoomImage' -as [type])) {
    Add-Type -Path "$PSScriptRoot\LoomImage.cs" -ReferencedAssemblies System.Drawing
}
if (!$Output) { $Output = Join-Path (Split-Path $PSScriptRoot) 'results' }
$dir = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output))
foreach ($pattern in $Photo) {
    foreach ($item in (Get-Item -Path $pattern)) {
        $prefix = Join-Path $dir.FullName $item.BaseName
        [LoomImage]::Process($item.FullName, $prefix)
        "$prefix-2x.png"
    }
}
