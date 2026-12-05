namespace WhisperCLI
{
    internal record TranscriptionInput(IReadOnlyList<MediaFile> Files, bool FolderMode);
}
