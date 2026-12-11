import Foundation
import SwiftUI
import Photos

enum Res: Int, CaseIterable, Identifiable {
    case original = 0, p1080 = 1080, p720 = 720, p480 = 480
    var id: Int { rawValue }
    var title: String { self == .original ? "Как в оригинале" : "\(rawValue)p" }
}

enum FPS: Int, CaseIterable, Identifiable {
    case original = 0, f24 = 24, f25 = 25, f30 = 30, f50 = 50, f60 = 60
    var id: Int { rawValue }
    var title: String { self == .original ? "Как в оригинале" : "\(rawValue) к/с" }
}

enum Deint: Int, CaseIterable, Identifiable {
    case none = 0, to30 = 1, to60 = 2
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .none: return "Оставить как есть"
        case .to30: return "Убрать «гребёнку»: 60i → 30p"
        case .to60: return "Убрать «гребёнку»: 60i → 60p"
        }
    }
}

enum Quality: Int, CaseIterable, Identifiable {
    case high = 0, medium, compact
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .high: return "Высокое"
        case .medium: return "Среднее"
        case .compact: return "Компактное"
        }
    }
    var mbps: Double {
        switch self {
        case .high: return 20
        case .medium: return 10
        case .compact: return 5
        }
    }
}

struct ConvItem: Identifiable {
    let id = UUID()
    let url: URL
    var name: String
    var size: Int64
    var status = "В очереди"
    var progress = 0.0
    var output: URL?
    var failed = false
}

@MainActor
final class ConverterVM: ObservableObject {
    @Published var items: [ConvItem] = []
    @Published var res: Res = .original
    @Published var fps: FPS = .original
    @Published var deint: Deint = .none
    @Published var quality: Quality = .medium
    @Published var busy = false

    var settings: Settings {
        Settings(heightLimit: res.rawValue, fps: fps.rawValue,
                 deint: deint.rawValue, bitrateMbps: quality.mbps)
    }

    var reencode: Bool { settings.needsReencode }

    var hint: String {
        reencode
            ? "Видео будет перекодировано. Это дольше, зато можно менять качество, разрешение и частоту кадров."
            : "Видео не перекодируется, а пересобирается в MP4. Это быстро и без потери качества."
    }

    func add(_ urls: [URL]) {
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if scoped { u.stopAccessingSecurityScopedResource() }
            items.append(ConvItem(url: u, name: u.lastPathComponent, size: Int64(size)))
        }
    }

    func clear() {
        guard !busy else { return }
        items.removeAll()
    }

    func convertAll() {
        guard !busy else { return }
        busy = true
        let s = settings
        Task {
            for id in items.map({ $0.id }) {
                guard let it = items.first(where: { $0.id == id }), it.output == nil else { continue }
                await convert(id: id, s: s)
            }
            busy = false
        }
    }

    private func update(_ id: UUID, _ change: (inout ConvItem) -> Void) {
        if let i = items.firstIndex(where: { $0.id == id }) {
            change(&items[i])
        }
    }

    private func uniqueURL(base: String) -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var url = docs.appendingPathComponent(base + ".mp4")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = docs.appendingPathComponent("\(base) \(n).mp4")
            n += 1
        }
        return url
    }

    private func convert(id: UUID, s: Settings) async {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let fm = FileManager.default
        let tmpIn = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mts")
        let tmpOut = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer {
            try? fm.removeItem(at: tmpIn)
            try? fm.removeItem(at: tmpOut)
        }

        update(id) { $0.status = "Копирую файл…"; $0.progress = 0; $0.failed = false }

        do {
            let scoped = item.url.startAccessingSecurityScopedResource()
            defer { if scoped { item.url.stopAccessingSecurityScopedResource() } }
            try fm.copyItem(at: item.url, to: tmpIn)

            update(id) { $0.status = s.needsReencode ? "Перекодирую…" : "Конвертирую…" }
            try await FFmpegRunner.run(input: tmpIn.path, output: tmpOut.path, s: s) { [weak self] p in
                Task { @MainActor in self?.update(id) { $0.progress = p } }
            }

            let final = uniqueURL(base: item.url.deletingPathExtension().lastPathComponent)
            try fm.moveItem(at: tmpOut, to: final)
            update(id) {
                $0.output = final
                $0.progress = 1
                $0.status = "Готово"
            }
        } catch {
            update(id) {
                $0.failed = true
                $0.status = "Ошибка: " + error.localizedDescription
            }
        }
    }

    func saveToPhotos(_ id: UUID) async {
        guard let url = items.first(where: { $0.id == id })?.output else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            update(id) { $0.status = "Нет доступа к Фото. Разрешите в Настройках." }
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            update(id) { $0.status = "Сохранено в Фото" }
        } catch {
            update(id) { $0.status = "Не удалось сохранить в Фото: " + error.localizedDescription }
        }
    }
}
