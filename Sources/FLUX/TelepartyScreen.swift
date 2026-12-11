import SwiftUI

struct TelepartyScreen: View {
    @ObservedObject private var party = TelepartySession.shared
    @State private var code = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(party.status, systemImage: party.active ? "person.2.fill" : "person.2")
                    if !party.code.isEmpty {
                        HStack {
                            Text(party.code).font(.title.monospacedDigit())
                            Spacer()
                            Button("Copy") { UIPasteboard.general.string = party.code }
                        }
                    }
                    if party.active { Text("\(party.memberCount) members • \(party.isHost ? "Host" : "Guest")") }
                    if let error = party.error { Text(error).foregroundStyle(.red) }
                }
                if !party.active && !party.connecting {
                    Section("Start a room") { Button("Host Teleparty") { party.host() } }
                    Section("Join desktop or iPhone") {
                        TextField("Five-digit room code", text: $code).keyboardType(.numberPad)
                        Button("Join") { party.join(code) }.disabled(code.count != 5)
                    }
                    if !party.recentRooms.isEmpty {
                        Section("Recent rooms") {
                            ForEach(party.recentRooms, id: \.self) { room in Button("Rejoin \(room)") { party.join(room) } }
                        }
                    }
                } else {
                    Section {
                        if let item = party.currentMedia {
                            Button("Watch \(item.title)") { party.requestedMedia = item; dismiss() }
                        }
                        Button(party.connecting ? "Cancel" : "Leave room", role: .destructive) { party.leave() }
                    }
                }
            }
            .navigationTitle("Teleparty").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
