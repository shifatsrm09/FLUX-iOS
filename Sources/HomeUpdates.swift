import Combine
import Dispatch

// Forward only changes used by the tab container. Playback timestamps,
// transfer progress and room membership stay with their individual views.
@MainActor
final class HomeUpdates: ObservableObject {
    let media = HomeMediaCache()
    let library: OfflineLibrary
    let party: TelepartySession
    @Published private var revision = 0
    private var subscription: AnyCancellable?

    init(library: OfflineLibrary, party: TelepartySession = .shared) {
        self.library = library
        self.party = party
        subscription = Publishers.Merge6(
            library.$items.dropFirst().map { _ in () },
            library.$collecting.dropFirst().map { _ in () },
            library.$error.dropFirst().map { _ in () },
            party.$active.dropFirst().map { _ in () },
            party.$connecting.dropFirst().map { _ in () },
            party.$status.dropFirst().map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in self?.revision &+= 1 }
    }
}
