//
//  SearchSheet.swift
//  safeFLY
//
//  Place search, opened from the magnifying glass on the map. Built like a Settings page: a
//  two-tone title that says what the list holds, the app's own search field, the results on
//  one card with settings-style rows, notes underneath. Picking a place moves the map there.
//

import SwiftUI

struct SearchSheet: View {
    @EnvironmentObject private var searchManager: SearchManager
    @EnvironmentObject private var providersStore: ProvidersStore
    @EnvironmentObject private var droneSettings: DroneSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var network = NetworkMonitor.shared

    @State private var search = ""
    @State private var resolvingID: SearchSuggestion.ID?
    @State private var showResolveError = false
    @FocusState private var fieldFocused: Bool

    private func t(_ key: String, _ comment: String = "") -> String {
        NSLocalizedString(key, comment: comment)
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The countries search covers: those with at least one data source switched on.
    private var countries: [ProviderCountry] {
        ProviderCountries.all.filter { country in
            country.providerIDs.contains { providersStore.isProviderActive($0) }
        }
    }

    var body: some View {
        SheetPage(title: t("SEARCH_TITLE", "Search page title"), detail: detailLine) {
            searchField
            content
        }
        .animation(.snappy, value: searchManager.suggestions)
        .animation(.snappy, value: network.isOnline)
        .onChange(of: search) { _, newValue in
            searchManager.updateQuery(newValue)
        }
        // Back online: run what's in the field again, it failed while offline.
        .onChange(of: network.isOnline) { _, online in
            if online { searchManager.updateQuery(search) }
        }
        .task {
            #if DEBUG
            if let query = ScreenshotMode.searchQuery { search = query }
            #endif
            // Straight to typing, once the sheet is up. Not while offline: the keyboard would
            // only hide the note saying search can't work right now.
            try? await Task.sleep(for: .milliseconds(350))
            if network.isOnline { fieldFocused = true }
        }
        .onDisappear {
            searchManager.clear()
        }
        .alert("Couldn't open that place", isPresented: $showResolveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again or pick another result.")
        }
        .sensoryFeedback(.selection, trigger: resolvingID) { _, new in new != nil }
        .sensoryFeedback(.error, trigger: showResolveError) { _, new in new }
    }

    // MARK: Parts

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.body.weight(.semibold))
                .foregroundStyle(DS.Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField(
                "",
                text: $search,
                prompt: Text("Search location").foregroundStyle(DS.Palette.muted)
            )
            .font(.body)
            .foregroundStyle(DS.Palette.ink)
            .focused($fieldFocused)
            .submitLabel(.search)
            .autocorrectionDisabled()
            .onSubmit {
                // Return takes the top result.
                if let first = searchManager.suggestions.first { select(first) }
            }
            if !search.isEmpty {
                Button {
                    search = ""
                    fieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(DS.Palette.muted)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("SEARCH_CLEAR", "Accessibility label of the button that empties the search field"))
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .frame(minHeight: 54)
        .background(DS.Palette.card, in: Capsule())
    }

    /// The title's second line: what the page shows right now.
    private var detailLine: String {
        if !network.isOnline {
            return t("SEARCH_SUBTITLE_OFFLINE", "Search page subtitle without an internet connection")
        }
        if query.isEmpty {
            return t("SEARCH_SUBTITLE_EMPTY", "Search page subtitle before typing")
        }
        let count = searchManager.suggestions.count
        if count == 1 {
            return t("SEARCH_COUNT_ONE", "Search page subtitle: one result")
        }
        if count > 1 {
            return String(format: t("SEARCH_COUNT_MANY %ld", "Search page subtitle: several results"), count)
        }
        return searchManager.isLoading
            ? t("SEARCH_SUBTITLE_LOADING", "Search page subtitle while searching")
            : t("SEARCH_SUBTITLE_NONE", "Search page subtitle: nothing found")
    }

    @ViewBuilder
    private var content: some View {
        if !network.isOnline {
            NoteCard(
                symbol: "wifi.slash",
                title: t("SEARCH_OFFLINE_TITLE", "Search page card title without an internet connection"),
                text: t("SEARCH_OFFLINE_TEXT", "Search page card text: search needs the internet, what still works offline")
            )
            .transition(.opacity)
        } else if !searchManager.suggestions.isEmpty {
            resultsCard
        } else if query.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SheetNote(text: t("Find a town, address, or landmark to move the map there."))
                if !countries.isEmpty {
                    SheetNote(text: String(
                        format: t("SEARCH_COUNTRIES_NOTE %@", "Search page note: the countries search covers, as a list"),
                        countries.map(\.localizedName).formatted(.list(type: .and))
                    ))
                }
            }
        } else if searchManager.isLoading {
            skeletonCard
        } else {
            SheetNote(text: String(
                format: t("SEARCH_NONE_NOTE %@", "Search page note when nothing was found; the query"),
                query
            ))
        }
    }

    private var resultsCard: some View {
        CardGroup {
            ForEach(searchManager.suggestions) { suggestion in
                Button {
                    select(suggestion)
                } label: {
                    row(for: suggestion)
                }
                .buttonStyle(.plain)
                // One lookup at a time: the rows stay tappable-looking but inert while a
                // selection resolves, so a second tap can't race the first.
                .disabled(resolvingID != nil)
            }
        }
    }

    // Same metrics as a SettingsRow; the title keeps the completer's bold highlights.
    private func row(for suggestion: SearchSuggestion) -> some View {
        HStack(spacing: 14) {
            RowSymbol(name: "mappin")
                .frame(width: 38, height: 38)
                .background(DS.Palette.fill, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(suggestion.title)
                    .font(.body)
                    .foregroundStyle(DS.Palette.ink)
                    .lineLimit(1)
                if !suggestion.subtitle.isEmpty {
                    Text(suggestion.subtitle)
                        .font(.dsLabel)
                        .foregroundStyle(DS.Palette.secondaryInk)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if resolvingID == suggestion.id {
                ProgressView().controlSize(.small)
            } else {
                RowChevron()
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// Placeholder rows while the first results load, shaped like the real ones.
    private var skeletonCard: some View {
        CardGroup {
            ForEach(0..<4, id: \.self) { index in
                HStack(spacing: 14) {
                    Circle()
                        .fill(DS.Palette.fill)
                        .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 6) {
                        SkeletonBlock(width: [150, 190, 130, 170][index], height: 14)
                        SkeletonBlock(width: [110, 90, 120, 100][index], height: 10)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 10)
            }
        }
        .skeletonPulse()
        .accessibilityLabel(t("SEARCH_SUBTITLE_LOADING"))
    }

    // MARK: Actions

    private func select(_ suggestion: SearchSuggestion) {
        guard resolvingID == nil else { return }
        resolvingID = suggestion.id
        Task {
            let coordinate = await searchManager.resolve(suggestion)
            resolvingID = nil
            guard let coordinate else {
                showResolveError = true
                return
            }
            fieldFocused = false
            droneSettings.searchedCoordinate = coordinate
            dismiss()
        }
    }
}
