import AppKit
import SwiftUI

struct ProjectDeliveryHistoryView: View {
    let packageURL: URL
    @State private var history: [ProjectDeliveryReceipt] = []
    @State private var resolvedURL: URL?
    @State private var showsHistory = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let receipt = history.first {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(appLocalized("最近导出")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        if history.count > 1 {
                            Button(appLocalized("导出记录")) { showsHistory = true }
                                .font(.caption).buttonStyle(.link)
                                .accessibilityIdentifier("delivery.history")
                                .popover(isPresented: $showsHistory) {
                                    ScrollView {
                                        VStack(alignment: .leading, spacing: 14) {
                                            ForEach(history) { item in
                                                row(item, url: item.resolvedURL())
                                                if item.id != history.last?.id { Divider() }
                                            }
                                        }
                                        .padding(15)
                                    }
                                    .frame(width: 355, height: min(CGFloat(history.count) * 90, 360))
                                }
                        }
                    }
                    row(receipt, url: resolvedURL)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { refresh() }
        .onChange(of: packageURL) { _, _ in showsHistory = false; refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .projectDeliveryDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func row(_ receipt: ProjectDeliveryReceipt, url: URL?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text((url ?? receipt.outputURL).lastPathComponent)
                    .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                let timestamp = receipt.completedAt.formatted(date: .abbreviated, time: .shortened)
                let scope = appLocalized(receipt.isSelection ? "选区" : "全片")
                let format = url == nil ? appLocalized("文件已移除或变更") : mediaDetail(receipt)
                Text("\(timestamp) · \(scope) · \(format)")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 2)
            if url != nil {
                Button { open(receipt, inFinder: false) } label: { Image(systemName: "play.fill") }
                    .accessibilityLabel(appLocalized("播放导出文件")).help(appLocalized("播放导出文件"))
                    .accessibilityIdentifier("delivery.play")
                Button { open(receipt, inFinder: true) } label: { Image(systemName: "folder") }
                    .accessibilityLabel(appLocalized("在 Finder 中显示导出文件")).help(appLocalized("在 Finder 中显示导出文件"))
                    .accessibilityIdentifier("delivery.reveal")
            }
        }
        .buttonStyle(.borderless)
        .help((url ?? receipt.outputURL).path)
    }

    private func mediaDetail(_ receipt: ProjectDeliveryReceipt) -> String {
        let info = receipt.media
        let format = info.hasVideo ? (info.hasAudio ? "MP4" : appLocalized("无声 MP4")) : "M4A"
        let length = ExportStatus.durationText(info.duration)
        let size = ByteCountFormatter.string(fromByteCount: info.byteCount, countStyle: .file)
        return "\(format) · \(length) · \(size)"
    }

    private func refresh() {
        history = ProjectDeliveryLedger.shared.history(for: packageURL)
        resolvedURL = history.first?.resolvedURL()
    }

    private func open(_ receipt: ProjectDeliveryReceipt, inFinder: Bool) {
        guard let url = receipt.resolvedURL() else { refresh(); return }
        if inFinder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        else { NSWorkspace.shared.open(url) }
    }
}
