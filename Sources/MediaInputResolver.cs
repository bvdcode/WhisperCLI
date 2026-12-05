using Serilog;
using Serilog.Events;
using Xabe.FFmpeg;

namespace WhisperCLI
{
    internal static class MediaInputResolver
    {
        public static async Task<TranscriptionInput?> ResolveAsync(AppOptions options, ILogger logger, CancellationToken token)
        {
            if (!string.IsNullOrWhiteSpace(options.FolderPath))
            {
                if (!string.IsNullOrWhiteSpace(options.InputFilePath))
                {
                    logger.Error("Specify either an input file or --folder, not both.");
                    return null;
                }

                DirectoryInfo folder = new(options.FolderPath);
                if (!folder.Exists)
                {
                    logger.Error("Input folder does not exist: {folderPath}", options.FolderPath);
                    return null;
                }

                return await ScanFolderAsync(folder, options, logger, token);
            }

            if (string.IsNullOrWhiteSpace(options.InputFilePath))
            {
                return new TranscriptionInput([], false);
            }

            DirectoryInfo inputDirectory = new(options.InputFilePath);
            if (inputDirectory.Exists)
            {
                return await ScanFolderAsync(inputDirectory, options, logger, token);
            }

            FileInfo inputFile = new(options.InputFilePath);
            if (!inputFile.Exists)
            {
                logger.Error("Input file or folder does not exist: {inputFilePath}", options.InputFilePath);
                return null;
            }

            MediaFile? mediaFile = await ProbeAudioAsync(inputFile, false, logger, token);
            if (mediaFile is null)
            {
                Environment.ExitCode = 1;
                return null;
            }

            return new TranscriptionInput([mediaFile], false);
        }

        private static async Task<TranscriptionInput?> ScanFolderAsync(DirectoryInfo folder, AppOptions options, ILogger logger, CancellationToken token)
        {
            logger.Information("Scanning folder: {folderPath}", folder.FullName);
            List<MediaFile> files = [];
            foreach (FileInfo file in MediaFileScanner.EnumeratePending(folder, options.Recursive, options.Format, logger, token))
            {
                MediaFile? mediaFile = await ProbeAudioAsync(file, true, logger, token);
                if (mediaFile is not null)
                {
                    files.Add(mediaFile);
                }
            }

            if (files.Count == 0)
            {
                logger.Warning("No media files require transcription in folder: {folderPath}", folder.FullName);
                return null;
            }

            logger.Information("Found {count} media file(s) in {folderPath}.", files.Count, folder.FullName);
            return new TranscriptionInput(files, true);
        }

        private static async Task<MediaFile?> ProbeAudioAsync(FileInfo file, bool folderMode, ILogger logger, CancellationToken token)
        {
            await FFmpegBootstrapper.EnsureAvailableAsync(logger, token).ConfigureAwait(false);
            try
            {
                IMediaInfo mediaInfo = await FFmpeg.GetMediaInfo(file.FullName, token);
                token.ThrowIfCancellationRequested();
                IAudioStream? audioStream = mediaInfo.AudioStreams.FirstOrDefault();
                if (audioStream is null)
                {
                    logger.Write(folderMode ? LogEventLevel.Information : LogEventLevel.Error,
                        "Skipping {inputFile}: no audio stream found.", file.FullName);
                    return null;
                }

                return new MediaFile(file, audioStream);
            }
            catch (Exception ex) when (folderMode && !token.IsCancellationRequested && ex is not OperationCanceledException)
            {
                logger.Debug(ex, "Skipping non-media file: {filePath}", file.FullName);
                return null;
            }
        }
    }
}
