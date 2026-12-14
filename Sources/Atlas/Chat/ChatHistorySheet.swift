import SwiftUI
import AtlasKit
import AtlasUI

/// Past conversations: search, load more, pick one. "New chat" starts fresh.
struct ChatHistorySheet: View {
    @Bindable var ctl: ChatController
    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                look.palette.page.ignoresSafeArea()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if let e = ctl.historyError {
                            Text(e)
                                .font(look.body)
                                .foregroundStyle(look.palette.ink2)
                                .padding(.vertical, 12)
                        }
                        ForEach(ctl.history, id: \.conv) { c in
                            Button {
                                Task { await ctl.openConversation(c.conv) }
                            } label: {
                                row(c)
                            }
                            .buttonStyle(.plain)
                        }
                        if ctl.historyLoading {
                            SkeletonBlock(height: 18).padding(.vertical, 12)
                        } else if ctl.history.isEmpty && ctl.historyError == nil {
                            Text(ctl.historyQuery.isEmpty ? "No past chats yet." : "Nothing found.")
                                .font(look.body)
                                .foregroundStyle(look.palette.ink2)
                                .padding(.vertical, 12)
                        }
                        if ctl.historyMore && !ctl.historyLoading {
                            PillButton("Load more", style: .secondary) {
                                Task { await ctl.loadHistory(more: true) }
                            }
                            .padding(.vertical, 12)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .navigationTitle("Past chats")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $ctl.historyQuery, prompt: "Search chats")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New chat") {
                        ctl.newChat()
                        dismiss()
                    }
                }
            }
        }
        .presentationBackground(look.palette.page)
        .task(id: ctl.historyQuery) {
            // Wait for a pause in typing, then search.
            if !ctl.historyQuery.isEmpty {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
            }
            await ctl.loadHistory(more: false)
        }
    }

    private func row(_ c: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(c.title.isEmpty ? "Chat" : c.title)
                .font(look.body)
                .foregroundStyle(look.palette.ink)
                .lineLimit(2)
            let preview = c.preview.trimmingCharacters(in: .whitespacesAndNewlines)
            if !preview.isEmpty {
                Text(preview)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
                    .lineLimit(2)
            }
            Text(Date(timeIntervalSince1970: c.updatedAt).formatted(date: .abbreviated, time: .shortened))
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(look.palette.line).frame(height: 1)
        }
    }
}
