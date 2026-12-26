import SwiftUI

struct PlacesView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: ForecastModel
    @AppStorage("favoritePlaces") private var favoritesData = PlacesView.initialFavorites
    @State private var query = ""
    @State private var results: [ForecastPlace] = []
    @State private var searched = ""
    @State private var searchFailed = false
    @State private var requestedLocation = false

    private static let initialFavorites = (try? JSONEncoder().encode([ForecastPlace.prague])) ?? Data()

    private var favorites: [ForecastPlace] {
        (try? JSONDecoder().decode([ForecastPlace].self, from: favoritesData)) ?? []
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                if term.isEmpty {
                    Section {
                        Button {
                            requestedLocation = true
                            model.locate()
                        } label: {
                            HStack {
                                Label("Použít moji polohu", systemImage: "location.fill")
                                Spacer()
                                if model.locating { ProgressView() }
                            }
                        }
                        .disabled(model.locating)

                        if let message = model.locationError {
                            Text(message).font(.footnote).foregroundStyle(.secondary)
                        }
                    }

                    if !favorites.isEmpty {
                        Section("Oblíbená místa") {
                            ForEach(favorites) { place in row(place) }
                                .onDelete { indexes in
                                    var updated = favorites
                                    updated.remove(atOffsets: indexes)
                                    favoritesData = (try? JSONEncoder().encode(updated)) ?? Data()
                                }
                        }
                    }
                } else if term.count < 2 {
                    Text("Zadejte alespoň dva znaky.").foregroundStyle(.secondary)
                } else if searched != term {
                    ProgressView("Hledám místa…")
                } else if searchFailed {
                    Text("Vyhledávání není dostupné. Zkontrolujte připojení a zkuste to znovu.")
                        .foregroundStyle(.secondary)
                    Button("Zkusit znovu") { Task { await search(term) } }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: term)
                } else {
                    ForEach(results) { place in row(place) }
                }
            }
            .navigationTitle("Výběr místa")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Obec nebo PSČ")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zavřít") { dismiss() }
                }
            }
            .task(id: term) {
                await search(term)
            }
            .onChange(of: model.locating) { _, isLocating in
                guard requestedLocation, !isLocating else { return }
                requestedLocation = false
                if model.place?.isGPS == true, model.locationError == nil { dismiss() }
            }
        }
    }

    private func row(_ place: ForecastPlace) -> some View {
        let saved = favorites.contains { $0.id == place.id }
        return HStack {
            Button {
                model.choose(place)
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(place.displayName).foregroundStyle(.primary)
                        if let region = place.displayRegion, region != place.displayName {
                            Text(region).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if model.place?.id == place.id {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                var updated = favorites
                if saved {
                    updated.removeAll { $0.id == place.id }
                } else {
                    updated.append(place)
                }
                favoritesData = (try? JSONEncoder().encode(updated)) ?? Data()
            } label: {
                Image(systemName: saved ? "star.fill" : "star")
                    .foregroundStyle(saved ? Color.orange : Color.secondary)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(saved ? Text("Odebrat z oblíbených") : Text("Přidat k oblíbeným"))
        }
    }

    private func search(_ query: String) async {
        guard query.count > 1 else { return }
        searched = ""
        searchFailed = false
        let normalized = query.filter { !$0.isWhitespace }
        let searchQuery = normalized.count == 5 && normalized.allSatisfy(\.isNumber) ? normalized : query
        do {
            try await Task.sleep(for: .milliseconds(300))
            let matches = try await ForecastAPI.search(searchQuery)
            guard !Task.isCancelled, query == term else { return }
            results = matches
            searched = query
        } catch {
            guard !Task.isCancelled, query == term else { return }
            searchFailed = true
            searched = query
        }
    }
}
