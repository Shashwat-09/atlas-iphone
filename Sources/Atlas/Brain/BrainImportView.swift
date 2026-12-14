import SwiftUI
import UniformTypeIdentifiers
import AtlasKit
import AtlasUI

/// Sends a ChatGPT or Claude export to the laptop, with real upload progress, then follows how far the laptop got.
/// Same laptop calls as the web: POST /api/import, phone.import.status, phone.import.cancel.
@MainActor @Observable
final class BrainImporter {
    struct Upload: Equatable {
        var name: String
        var size: Int
        var pct: Double
    }

    private(set) var status: BrainImportStatus?
    private(set) var upload: Upload?
    private(set) var uploadError: String?
    private(set) var offline = false
    private var uploading: Task<Void, Never>?

    var sending: Bool { upload != nil }
    var reading: Bool { !sending && status?.reading == true }
    var failText: String? {
        if sending { return nil }
        if let e = uploadError { return e }
        if status?.state == "error" {
            let e = status?.error ?? ""
            return e.isEmpty ? BrainImportText.cantRead : e
        }
        return nil
    }

    func refresh(model: AtlasModel) async {
        guard let link = try? model.requireLink() else {
            offline = true
            return
        }
        do {
            status = try await AtlasAPI.importStatus(link)
            offline = false
        } catch {
            offline = true
        }
    }

    func stop(model: AtlasModel) async {
        guard let link = try? model.requireLink() else {
            offline = true
            return
        }
        do {
            status = try await AtlasAPI.importCancel(link)
        } catch {
            offline = true
        }
    }

    func cancelUpload() {
        uploading?.cancel()
        uploading = nil
    }

    func send(model: AtlasModel, picked: URL) {
        uploadError = nil
        guard let account = model.account else {
            uploadError = BrainImportText.noReach
            return
        }
        let name = picked.lastPathComponent
        let scoped = picked.startAccessingSecurityScopedResource()
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("atlas-import-\(UUID().uuidString)")
        do {
            try FileManager.default.copyItem(at: picked, to: temp)
            if scoped { picked.stopAccessingSecurityScopedResource() }
        } catch {
            if scoped { picked.stopAccessingSecurityScopedResource() }
            uploadError = BrainImportText.cantRead
            return
        }
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: temp.path)[.size]) as? NSNumber)?.intValue ?? 0
        upload = Upload(name: name, size: bytes, pct: 0)
        let request = AtlasAPI.importRequest(account: account, fileName: name)
        uploading?.cancel()
        uploading = Task { [weak self] in
            defer { try? FileManager.default.removeItem(at: temp) }
            let progress = UploadProgress { pct in
                Task { @MainActor [weak self] in
                    if var u = self?.upload { u.pct = pct; self?.upload = u }
                }
            }
            do {
                let (data, response) = try await URLSession.shared.upload(for: request, fromFile: temp, delegate: progress)
                if Task.isCancelled { return }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                self?.finish(code: code, body: body)
            } catch {
                if Task.isCancelled { return }
                self?.upload = nil
                self?.uploadError = BrainImportText.noReach
            }
        }
    }

    private func finish(code: Int, body: [String: Any]?) {
        upload = nil
        if let e = BrainImportText.uploadError(code: code, body: body) {
            uploadError = e
        } else if let s = BrainImportStatus(json: body) {
            status = s
        }
    }
}

/// Tells how much of the file has gone up.
private final class UploadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let handler: @Sendable (Double) -> Void

    init(_ handler: @escaping @Sendable (Double) -> Void) {
        self.handler = handler
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        handler(max(0, min(100, Double(totalBytesSent) / Double(totalBytesExpectedToSend) * 100)))
    }
}

/// "Bring in your history".
struct BrainImportView: View {
    let onClose: () -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @State private var importer = BrainImporter()
    @State private var picking = false

    var body: some View {
        AtlasPage {
            Button(action: onClose) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Brain")
                }
                .font(look.body)
                .foregroundStyle(look.palette.accent)
                .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PageTitle("Bring in your history")
            if importer.offline {
                notice("Can't reach your laptop", "Brain opens when the laptop is on.", urgent: true)
            }
            if let fail = importer.failText {
                notice(BrainImportText.failTitle, fail, urgent: true)
                sources
                PillButton("Choose another file") { picking = true }
            } else {
                Text(BrainImportText.intro).font(look.body).foregroundStyle(look.palette.ink2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                sources
                progress
            }
        }
        .background(look.palette.page.ignoresSafeArea())
        .fileImporter(isPresented: $picking, allowedContentTypes: [.zip, .json, .data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                importer.send(model: model, picked: url)
            }
        }
        .task { await importer.refresh(model: model) }
        .task(id: importer.reading) {
            while importer.reading && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }
                await importer.refresh(model: model)
            }
        }
        .onDisappear { importer.cancelUpload() }
    }

    private var sources: some View {
        VStack(spacing: 0) {
            Text("From").font(look.caption).foregroundStyle(look.palette.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if importer.failText != nil {
                AtlasRow("ChatGPT", detail: "Settings, Data controls, Export data") { EmptyView() }
                AtlasRow("Claude", detail: "Settings, Privacy, Export data") { EmptyView() }
            } else {
                source("ChatGPT export")
                source("Claude export")
                source("A folder or zip")
            }
        }
    }

    private func source(_ title: String) -> some View {
        Button {
            picking = true
        } label: {
            AtlasRow(title) { Image(systemName: "chevron.right") }
        }
        .buttonStyle(.plain)
        .disabled(importer.sending)
    }

    @ViewBuilder
    private var progress: some View {
        if let up = importer.upload {
            job(up.name, BrainImportText.size(up.size), value: up.pct, text: BrainImportText.sending)
        } else if importer.reading, let s = importer.status {
            job(s.file, BrainImportText.size(s.size), value: s.percent, text: s.readingText)
            PillButton("Stop", style: .secondary) {
                Task { await importer.stop(model: model) }
            }
        } else if let s = importer.status {
            switch s.state {
            case "review": notice(BrainImportText.reviewTitle, s.reviewText, urgent: false)
            case "done": notice(BrainImportText.doneTitle, BrainImportText.doneText, urgent: false)
            case "cancelled": Text(BrainImportText.stopped).font(look.body).foregroundStyle(look.palette.ink2)
            default: EmptyView()
            }
        }
    }

    private func job(_ name: String, _ size: String, value: Double, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Now").font(look.caption).foregroundStyle(look.palette.ink2)
            HStack {
                Text(name).font(look.body.weight(.semibold)).foregroundStyle(look.palette.ink).lineLimit(1)
                Spacer()
                Text(size).font(look.caption).foregroundStyle(look.palette.ink2)
            }
            ProgressView(value: value, total: 100).tint(look.palette.accent)
            Text(text).font(look.body).foregroundStyle(look.palette.ink2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func notice(_ title: String, _ text: String, urgent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(look.body.weight(.semibold)).foregroundStyle(urgent ? look.palette.bad : look.palette.ink)
            Text(text).font(look.body).foregroundStyle(look.palette.ink2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
