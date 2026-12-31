param(
    [Parameter(Mandatory=$true)][string]$Video,
    [double[]]$Seconds = @(12, 57, 110, 155),
    [string]$Output
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
Add-Type -AssemblyName System.Drawing
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and
    $_.GetParameters().Count -eq 1 -and $_.GetGenericArguments().Count -eq 1
} | Select-Object -First 1
function AwaitResult($op, [type]$type) {
    $asTask.MakeGenericMethod($type).Invoke($null, @($op)).GetAwaiter().GetResult()
}
$storage = [Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
$media = [Windows.Media.Editing.MediaClip,Windows.Media.Editing,ContentType=WindowsRuntime]
$frameType = [Windows.Graphics.Imaging.ImageStream,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$composition = [Windows.Media.Editing.MediaComposition,Windows.Media.Editing,ContentType=WindowsRuntime]::new()
$file = AwaitResult ($storage::GetFileFromPathAsync((Resolve-Path $Video).Path)) $storage
$clip = AwaitResult ($media::CreateFromFileAsync($file)) $media
$collection = [System.Collections.Generic.ICollection``1].MakeGenericType($media)
$collection.GetMethod('Add').Invoke($composition.Clips, @($clip))
$format = $clip.GetVideoEncodingProperties()
if (!$Output) { $Output = Join-Path (Split-Path $PSScriptRoot) 'samples' }
$dir = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Output))
foreach ($s in $Seconds) {
    $time = [TimeSpan]::FromSeconds($s)
    if ($s -lt 0 -or $time -ge $clip.OriginalDuration) { throw "Invalid timestamp: $s" }
    $path = Join-Path $dir.FullName "frame-$($time.TotalMilliseconds)ms.png"
    if (Test-Path $path) { throw "Already exists: $path" }
    $op = $composition.GetThumbnailAsync($time, $format.Width, $format.Height, 'NearestFrame')
    $frame = AwaitResult $op $frameType
    $stream = [IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($frame)
    try {
        $image = [Drawing.Image]::FromStream($stream)
        try { $image.Save($path, [Drawing.Imaging.ImageFormat]::Png) }
        finally { $image.Dispose() }
    } finally { $stream.Dispose(); $frame.Dispose() }
    $path
}
