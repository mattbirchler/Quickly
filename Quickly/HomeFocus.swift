import AppIntents
import QuicklyKit

/// macOS stores a stable layout ID in each Focus filter. Renaming a layout
/// doesn't disconnect a configured Focus.
nonisolated struct HomeLayoutEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Home layout")
    static let defaultQuery = HomeLayoutQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { .init(title: "\(name)") }
}

nonisolated struct HomeLayoutQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [HomeLayoutEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [HomeLayoutEntity] {
        await MainActor.run {
            HomeStore.shared.profiles.map { HomeLayoutEntity(id: $0.id.uuidString, name: $0.name) }
        }
    }
}

struct HomeFocus: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Use a Quickly Home layout"
    static let description = IntentDescription("Show this layout when the Focus is on.")
    @Parameter(title: "Home layout") var layout: HomeLayoutEntity?

    var displayRepresentation: DisplayRepresentation {
        .init(title: "\(layout?.name ?? "Automatic")")
    }

    @MainActor func perform() async throws -> some IntentResult {
        HomeStore.shared.focusID = layout.flatMap { UUID(uuidString: $0.id) }
        return .result()
    }
}
