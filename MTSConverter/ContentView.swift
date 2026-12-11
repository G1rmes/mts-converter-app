import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var vm = ConverterVM()
    @State private var picking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        picking = true
                    } label: {
                        Label("Выбрать MTS-файлы", systemImage: "film")
                    }
                    .disabled(vm.busy)
                }

                Section("Настройки") {
                    Picker("Разрешение", selection: $vm.res) {
                        ForEach(Res.allCases) { r in
                            Text(r.title).tag(r)
                        }
                    }
                    Picker("Частота кадров", selection: $vm.fps) {
                        ForEach(FPS.allCases) { f in
                            Text(f.title).tag(f)
                        }
                    }
                    Picker("Развёртка", selection: $vm.deint) {
                        ForEach(Deint.allCases) { d in
                            Text(d.title).tag(d)
                        }
                    }
                    if vm.reencode {
                        Picker("Качество", selection: $vm.quality) {
                            ForEach(Quality.allCases) { q in
                                Text(q.title).tag(q)
                            }
                        }
                    }
                    Text(vm.hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .disabled(vm.busy)

                if !vm.items.isEmpty {
                    Section("Файлы") {
                        ForEach(vm.items) { item in
                            ItemRow(item: item, vm: vm)
                        }
                    }
                }

                Section {
                    Button {
                        vm.convertAll()
                    } label: {
                        HStack {
                            Spacer()
                            Text(vm.busy ? "Идёт конвертация…" : "Конвертировать")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(vm.items.isEmpty || vm.busy)

                    if !vm.items.isEmpty && !vm.busy {
                        Button("Очистить список", role: .destructive) { vm.clear() }
                    }
                } footer: {
                    Text("Готовые файлы лежат в приложении «Файлы», в папке «На iPhone» → MTS Converter.")
                }
            }
            .navigationTitle("MTS → MP4")
            .fileImporter(
                isPresented: $picking,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    vm.add(urls)
                }
            }
        }
    }
}

struct ItemRow: View {
    let item: ConvItem
    let vm: ConverterVM

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name).fontWeight(.semibold)
                Spacer(minLength: 8)
                Text(sizeText).font(.footnote).foregroundStyle(.secondary)
            }
            ProgressView(value: item.progress)
            Text(item.status)
                .font(.footnote)
                .foregroundStyle(item.failed ? Color.red : Color.secondary)
            if let out = item.output {
                HStack(spacing: 16) {
                    ShareLink(item: out) {
                        Label("Поделиться", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        Task { await vm.saveToPhotos(item.id) }
                    } label: {
                        Label("В Фото", systemImage: "photo.on.rectangle")
                    }
                }
                .buttonStyle(.borderless)
                .font(.subheadline)
            }
        }
        .padding(.vertical, 4)
    }
}
