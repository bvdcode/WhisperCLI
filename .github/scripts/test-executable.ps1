param(
    [Parameter(Mandatory = $true)][string]$Executable,
    [Parameter(Mandatory = $true)][string]$OutputDirectory
)

$ErrorActionPreference = "Stop"
$Executable = [System.IO.Path]::GetFullPath($Executable)
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$inputFile = Join-Path $OutputDirectory "silence.wav"
$subtitleFile = [System.IO.Path]::ChangeExtension($inputFile, ".srt")
[System.IO.File]::WriteAllText($subtitleFile, 'Existing transcript')

$sampleRate = 16000
$audioBytes = [byte[]]::new($sampleRate * 2)
$writer = [System.IO.BinaryWriter]::new([System.IO.File]::Create($inputFile))
try {
    $writer.Write([System.Text.Encoding]::ASCII.GetBytes("RIFF"))
    $writer.Write([int](36 + $audioBytes.Length))
    $writer.Write([System.Text.Encoding]::ASCII.GetBytes("WAVEfmt "))
    $writer.Write([int]16)
    $writer.Write([short]1)
    $writer.Write([short]1)
    $writer.Write([int]$sampleRate)
    $writer.Write([int]($sampleRate * 2))
    $writer.Write([short]2)
    $writer.Write([short]16)
    $writer.Write([System.Text.Encoding]::ASCII.GetBytes("data"))
    $writer.Write([int]$audioBytes.Length)
    $writer.Write($audioBytes)
}
finally {
    $writer.Dispose()
}

$transcriptionOutput = (& $Executable -m TinyEn -l en -d 0 $inputFile 2>&1) -join [Environment]::NewLine
$transcriptionExitCode = $LASTEXITCODE
Set-Content -LiteralPath (Join-Path $OutputDirectory "transcription.log") -Value $transcriptionOutput -Encoding utf8NoBOM
if ($transcriptionExitCode -ne 0 -or -not (Test-Path -LiteralPath $subtitleFile) -or
    [System.IO.File]::ReadAllText($subtitleFile) -ceq 'Existing transcript' -or
    -not $transcriptionOutput.Contains("Transcription complete", [StringComparison]::Ordinal)) {
    Write-Host $transcriptionOutput
    throw "The standalone executable failed to load its native runtime and transcribe audio."
}
Write-Host 'Standalone file transcription replaced the existing transcript for an explicit input.'

$nestedDirectory = Join-Path $OutputDirectory 'nested'
New-Item -ItemType Directory -Path $nestedDirectory -Force | Out-Null
[System.IO.File]::WriteAllBytes((Join-Path $nestedDirectory 'complete.mp3'), [byte[]]::new(0))
$completedOutput = Join-Path $nestedDirectory 'complete.srt'
[System.IO.File]::WriteAllText($completedOutput, 'Existing transcript')
foreach ($arguments in @(@('--folder', $OutputDirectory), @($OutputDirectory))) {
    $scanOutput = (& $Executable @arguments -r -m TinyEn -d 0 2>&1) -join [Environment]::NewLine
    if ($LASTEXITCODE -ne 0 -or -not $scanOutput.Contains('transcript already exists', [StringComparison]::Ordinal) -or
        $scanOutput.Contains('Checking FFmpeg', [StringComparison]::Ordinal) -or
        $scanOutput.Contains('Creating WhisperProcessor', [StringComparison]::Ordinal) -or
        [System.IO.File]::ReadAllText($completedOutput) -cne 'Existing transcript') {
        Write-Host $scanOutput
        throw 'A folder with completed transcripts must finish without probing or loading the model.'
    }
}
Write-Host 'Completed recursive folder inputs were skipped before probing and model loading.'

$queueDirectory = Join-Path $OutputDirectory 'queue'
New-Item -ItemType Directory -Path $queueDirectory -Force | Out-Null
$ffmpeg = (Get-Command ffmpeg -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $ffmpeg) {
    $ffmpegName = $IsWindows ? 'ffmpeg.exe' : 'ffmpeg'
    $ffmpeg = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) "WhisperCLI/FFmpeg/$ffmpegName"
}
$videoOnly = Join-Path $queueDirectory 'no-audio.mp4'
$videoSubtitle = [System.IO.Path]::ChangeExtension($videoOnly, '.srt')
[System.IO.File]::Delete($videoSubtitle)
& $ffmpeg -nostdin -v error -y -f lavfi -i 'color=size=160x120:rate=1:duration=1' -c:v mpeg4 -an $videoOnly
if ($LASTEXITCODE -ne 0) { throw 'Failed to create the video-only fixture.' }

$videoOutput = (& $Executable $videoOnly -d 0 2>&1) -join [Environment]::NewLine
if ($LASTEXITCODE -ne 1 -or -not $videoOutput.Contains('no audio stream found', [StringComparison]::Ordinal) -or
    $videoOutput.Contains('Creating WhisperProcessor', [StringComparison]::Ordinal) -or (Test-Path -LiteralPath $videoSubtitle)) {
    Write-Host $videoOutput
    throw 'An explicit file without audio must report an error before loading the model.'
}

[System.IO.File]::Delete((Join-Path $queueDirectory 'recording.srt'))
Copy-Item -LiteralPath $inputFile -Destination (Join-Path $queueDirectory 'recording.wav') -Force
$audiobook = Join-Path $queueDirectory 'recording.m4b'
& $ffmpeg -nostdin -v error -y -i $inputFile -c:a aac -ar 44100 -f ipod $audiobook
if ($LASTEXITCODE -ne 0) { throw 'Failed to create the M4B audio fixture.' }
$videoWithAudio = Join-Path $queueDirectory 'with-audio.mp4'
$videoWithAudioSubtitle = [System.IO.Path]::ChangeExtension($videoWithAudio, '.srt')
[System.IO.File]::Delete($videoWithAudioSubtitle)
& $ffmpeg -nostdin -v error -y -i $videoOnly -i $audiobook -map 0:v:0 -map 1:a:0 -c copy $videoWithAudio
if ($LASTEXITCODE -ne 0) { throw 'Failed to add audio to the video fixture.' }

$queueOutput = (& $Executable --folder $queueDirectory -r -m TinyEn -l en -d 0 2>&1) -join [Environment]::NewLine
if ($LASTEXITCODE -ne 0 -or -not $queueOutput.Contains('Starting transcription for recording.m4b', [StringComparison]::Ordinal) -or
    ([regex]::Matches($queueOutput, 'Starting transcription for')).Count -ne 2 -or -not (Test-Path -LiteralPath $videoWithAudioSubtitle) -or
    -not $queueOutput.Contains('transcript already exists', [StringComparison]::Ordinal) -or
    -not $queueOutput.Contains('no audio stream found', [StringComparison]::Ordinal) -or (Test-Path -LiteralPath $videoSubtitle)) {
    Write-Host $queueOutput
    throw 'Folder processing must skip video without audio and avoid duplicate transcripts.'
}
Write-Host 'Folder processing transcribed the M4B and the video with audio, skipped the video without audio, and rechecked existing transcripts.'
