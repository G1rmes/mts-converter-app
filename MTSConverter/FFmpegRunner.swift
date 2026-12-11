import Foundation
import ffmpegkit

struct ConvError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Settings {
    var heightLimit: Int      // 0 = как в оригинале
    var fps: Int              // 0 = как в оригинале
    var deint: Int            // 0 = нет, 1 = 60i -> 30p, 2 = 60i -> 60p
    var bitrateMbps: Double   // для 1080p, масштабируется по разрешению

    var needsReencode: Bool { heightLimit > 0 || fps > 0 || deint > 0 }
}

enum FFmpegRunner {
    /// Длительность в секундах (для полоски прогресса).
    static func duration(of path: String) -> Double {
        let session = FFprobeKit.getMediaInformation(path)
        if let s = session?.getMediaInformation()?.getDuration(), let d = Double(s) {
            return d
        }
        return 0
    }

    static func command(input: String, output: String, s: Settings) -> String {
        var c = "-y -i '\(input)' -map 0:v:0 -map 0:a? "
        if !s.needsReencode {
            c += "-c:v copy "
        } else {
            var filters = [String]()
            if s.deint == 1 { filters.append("yadif=0:-1:0") }
            if s.deint == 2 { filters.append("yadif=1:-1:0") }
            if s.heightLimit > 0 { filters.append("scale=-2:\(s.heightLimit)") }
            if s.fps > 0 { filters.append("fps=\(s.fps)") }
            if !filters.isEmpty { c += "-vf '\(filters.joined(separator: ","))' " }

            let h = Double(s.heightLimit > 0 ? s.heightLimit : 1080)
            let k = (h / 1080.0) * (h / 1080.0)
            let kbps = max(1500, Int(s.bitrateMbps * 1000.0 * max(k, 0.25)))
            c += "-c:v h264_videotoolbox -b:v \(kbps)k -pix_fmt yuv420p -profile:v high -tag:v avc1 "
        }
        c += "-c:a aac -b:a 192k -movflags +faststart '\(output)'"
        return c
    }

    /// Запускает ffmpeg. progress получает значения 0...1.
    static func run(input: String, output: String, s: Settings,
                    progress: @escaping (Double) -> Void) async throws {
        let total = duration(of: input)
        let cmd = command(input: input, output: output, s: s)

        let result: (ok: Bool, log: String) = await withCheckedContinuation { cont in
            _ = FFmpegKit.executeAsync(cmd, withCompleteCallback: { session in
                let ok = ReturnCode.isSuccess(session?.getReturnCode())
                let log = session?.getAllLogsAsString() ?? ""
                cont.resume(returning: (ok, log))
            }, withLogCallback: nil, withStatisticsCallback: { stats in
                guard total > 0, let st = stats else { return }
                let t = Double(st.getTime()) / 1000.0
                progress(min(0.99, max(0, t / total)))
            })
        }

        if !result.ok {
            let tail = result.log.split(separator: "\n").suffix(4).joined(separator: "\n")
            throw ConvError("ffmpeg не справился.\n" + tail)
        }
    }
}
