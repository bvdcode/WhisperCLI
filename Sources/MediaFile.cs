using Xabe.FFmpeg;

namespace WhisperCLI
{
    internal record MediaFile(FileInfo File, IAudioStream AudioStream);
}
