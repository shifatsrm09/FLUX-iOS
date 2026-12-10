import SwiftUI

private struct Stream: Identifiable {
    let id = UUID()
    let url: URL
}

struct HomeView: View {
    @State private var address = ""
    @State private var stream: Stream?
    @State private var validationError: String?
    @AppStorage("lastStreamAddress") private var lastAddress = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Your next watch.")
                        .font(.largeTitle.bold())
                    Text("Open a direct video link from your media server.")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 16) {
                        Label("Open stream", systemImage: "play.rectangle")
                            .font(.title2.bold())
                        TextField("https://server/video.mkv", text: $address)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(openStream)
                            .accessibilityLabel("Video URL")
                        if let validationError {
                            Text(validationError).foregroundStyle(.red)
                        }
                        Button(action: openStream) {
                            Label("Play", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(20)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))

                    if !lastAddress.isEmpty {
                        Button {
                            address = lastAddress
                            openStream()
                        } label: {
                            Label("Reopen last stream", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    Text("BDIX sources require a network that can reach the source server.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .background(Color(red: 0.04, green: 0.04, blue: 0.055))
            .navigationTitle("FLUX")
            .fullScreenCover(item: $stream) { item in
                PlayerScreen(url: item.url)
            }
        }
    }

    private func openStream() {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            validationError = "Enter a complete HTTP or HTTPS video URL without embedded credentials."
            return
        }
        validationError = nil
        lastAddress = value
        stream = Stream(url: url)
    }
}
