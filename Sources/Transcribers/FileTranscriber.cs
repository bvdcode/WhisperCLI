using Serilog;
using System.Diagnostics;
using System.Text;
using Whisper.net;
using Xabe.FFmpeg;

namespace WhisperCLI.Transcribers
{
    internal class FileTranscriber(ILogger logger, WhisperVadProcessor? vad, bool detectLanguage)
    {
        private async Task<MemoryStream> ConvertToWaveStreamAsync(MediaFile mediaFile, CancellationToken token)
        {
            string targetFile = Path.Combine(AppPaths.ConversionsDirectory, $"{Path.GetFileNameWithoutExtension(mediaFile.File.Name)}-{Guid.NewGuid():N}.wav");
            IConversion conversion = FFmpeg.Conversions.New()
                .AddStream(mediaFile.AudioStream)
                .AddParameter($"-ar {SpeechChunker.SampleRate} -ac 1 -c:a pcm_s16le", ParameterPosition.PostInput)
                .SetOutput(targetFile);
            conversion.OnProgress += (sender, args) =>
            {
                logger.Information("Converting media to wave: {argsPercent}%", args.Percent);
            };
            try
            {
                await conversion.Start(token);
                byte[] bytes = await File.ReadAllBytesAsync(targetFile, token);
                return new MemoryStream(bytes);
            }
            finally
            {
                if (File.Exists(targetFile))
                {
                    File.Delete(targetFile);
                }
            }
        }

        public async Task<FileInfo> TranscribeAudioAsync(MediaFile mediaFile, WhisperProcessor processor, OutputFormat format, CancellationToken token)
        {
            FileInfo inputFile = mediaFile.File;
            await using MemoryStream waves = await ConvertToWaveStreamAsync(mediaFile, token);
            List<TranscriptSegment> segments = [];
            Stopwatch sw = Stopwatch.StartNew();
            logger.Information("Starting transcription for {inputFile}", inputFile.Name);
            await foreach (TranscriptSegment result in SpeechTranscriber.ProcessAsync(waves, processor, vad, logger, token, detectLanguage))
            {
                segments.Add(result);
            }
            logger.Information("Elapsed: {el}", sw.Elapsed.ToString(@"hh\:mm\:ss"));
            string outputFilePath = TranscriptFormatter.GetOutputPath(inputFile, format);
            await File.WriteAllTextAsync(outputFilePath, TranscriptFormatter.Format(segments, format), Encoding.UTF8, token);
            logger.Information("Transcription complete. Output saved to: {outputFilePath}", outputFilePath);
            return new FileInfo(outputFilePath);
        }
    }
}
