import SwiftUI

struct SubtitleSearchScreen: View {
    let title: String
    let attach: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("subtitleAPIKey") private var apiKey = ""
    @State private var query = ""
    @State private var language = UserDefaults.standard.string(forKey: "subtitleLanguage") ?? "en"
    @State private var results: [SubtitleResult] = []
    @State private var loading = false
    @State private var message: String?

    struct SubtitleResult: Identifiable {
        let id: Int
        let name: String
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("OpenSubtitles") {
                    SecureField("Application API key", text: $apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Movie or episode title", text: $query)
                    TextField("Language code", text: $language)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Search") { Task { await search() } }
                        .disabled(loading || apiKey.isEmpty || query.isEmpty)
                }
                if loading {
                    LoadingIndicator(label: "Loading subtitles", size: 24)
                        .frame(maxWidth: .infinity)
                }
                if let message { Text(message).foregroundStyle(.secondary) }
                ForEach(results) { result in
                    Button(result.name) { Task { await download(result) } }.disabled(loading)
                }
            }
            .navigationTitle("Find Subtitles")
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { query = title }
        }
    }

    private func request(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> Data {
        var components = URLComponents(string: "https://api.opensubtitles.com/api/v1/" + path)!
        components.queryItems = query.isEmpty ? nil : query
        var request = URLRequest(url: components.url!, timeoutInterval: 20)
        request.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue("FLUX iOS v0.1.0", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try await Catalog.request(request)
    }

    private func search() async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            let data = try await request("subtitles", query: [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "languages", value: language)
            ])
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let rows = object?["data"] as? [[String: Any]] ?? []
            results = rows.flatMap { row -> [SubtitleResult] in
                guard let attributes = row["attributes"] as? [String: Any],
                      let files = attributes["files"] as? [[String: Any]] else { return [] }
                return files.compactMap {
                    guard let id = $0["file_id"] as? Int else { return nil }
                    return SubtitleResult(id: id, name: $0["file_name"] as? String ?? "Subtitle")
                }
            }
            if results.isEmpty { message = "No subtitles found." }
        } catch { message = error.localizedDescription }
    }

    private func download(_ result: SubtitleResult) async {
        loading = true
        message = nil
        defer { loading = false }
        do {
            let body = try JSONSerialization.data(withJSONObject: ["file_id": result.id])
            let data = try await request("download", body: body)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let link = object?["link"] as? String, let url = MediaItem.webURL(link) else { throw URLError(.cannotParseResponse) }
            let subtitle = try await Catalog.request(URLRequest(url: url, timeoutInterval: 20))
            let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("srt")
            try subtitle.write(to: target, options: .atomic)
            attach(target)
            dismiss()
        } catch { message = "Subtitle download failed. Check your API key and account download allowance. \(error.localizedDescription)" }
    }
}
