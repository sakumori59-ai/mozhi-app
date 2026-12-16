import SwiftUI

/// Web lookup UI: she searches, results carry sources, tapping
/// a result opens it in the 小电脑 browser. Offline says so.
struct SearchView: View {
    @EnvironmentObject private var searchTool: WebSearchTool
    @Environment(\.dismiss) private var dismiss
    /// Hands the tapped result URL to the chat's browser opener.
    let onOpenURL: (String) -> Void

    @State private var query = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("查点什么", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .onSubmit { runSearch() }
                    Button("查") { runSearch() }
                        .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty
                                  || searchTool.isSearching)
                }
                .padding(12)

                if searchTool.isSearching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("她在查……").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                } else if let error = searchTool.lastSearchError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                }

                List {
                    ForEach(searchTool.results) { result in
                        Button {
                            onOpenURL(result.url)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(result.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                                    .multilineTextAlignment(.leading)
                                if !result.snippet.isEmpty {
                                    Text(result.snippet)
                                        .font(.footnote)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                }
                                Text(result.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
            .navigationTitle("联网查证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func runSearch() {
        let text = query
        Task { _ = await searchTool.search(query: text) }
    }
}
