//
//  ProviderDetailView.swift
//  safeFLY
//

import SwiftUI

struct ProviderDetailView: View {
    private struct DatasetSection: Identifiable {
        let title: String?
        var datasets: [ProviderDataset]

        var id: String {
            title ?? "ungrouped"
        }
    }

    @EnvironmentObject private var providersStore: ProvidersStore
    @ObservedObject var providerSession: ProviderSession
    @State private var isRefreshingStatus = false
    @State private var isDownloading = false
    @State private var downloadError: String? = nil

    // The size of the package this provider has stored on the device. Strictly on-disk: nothing
    // is downloaded, nothing is shown, so the row can never suggest the app is still holding
    // data the user just deleted.
    private var packageSizeText: String? {
        guard providerSession.packageSnapshot.isDownloaded,
              let bytes = providerSession.packageSnapshot.byteSize,
              bytes > 0 else {
            return nil
        }

        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var datasetSections: [DatasetSection] {
        var sections: [DatasetSection] = []

        for dataset in providerSession.datasetCatalog {
            if let index = sections.firstIndex(where: { $0.title == dataset.presentation.groupTitle }) {
                sections[index].datasets.append(dataset)
            } else {
                sections.append(DatasetSection(title: dataset.presentation.groupTitle, datasets: [dataset]))
            }
        }

        return sections
    }

    // The offline German package is deliberately stripped to flight-critical layers to keep it
    // small; this page spells out what it does and doesn't contain.
    private var isDIPULOffline: Bool {
        providerSession.provider.id == DIPULOfflineProvider.providerID
    }

    private var isEnabled: Bool {
        providersStore.isProviderEnabled(providerSession.provider.id)
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { providersStore.isProviderEnabled(providerSession.provider.id) },
            set: { providersStore.setProviderEnabled(providerSession.provider.id, isEnabled: $0) }
        )
    }

    /// The second title line: the provider's state in one or two words.
    private var titleDetail: String {
        if providerSession.provider.downloadURL != nil, !providerSession.packageSnapshot.isDownloaded {
            return ProviderAvailabilityStatus.downloadRequired.displayTitle
        }
        return isEnabled
            ? providerSession.statusSnapshot.providerStatus.displayTitle
            : NSLocalizedString("Disabled", comment: "Provider disabled status")
    }

    var body: some View {
        SheetPage(title: providerSession.provider.displayName, detail: titleDetail) {
            enablementSection

            let isDownloaded = providerSession.provider.downloadURL == nil || providerSession.packageSnapshot.isDownloaded
            if isDownloaded, isEnabled {
                statusSection
                datasetSectionsView

                if isDIPULOffline {
                    textGroup(
                        NSLocalizedString("Offline Package Contents", comment: "Offline DIPUL package contents section title"),
                        NSLocalizedString("DIPUL_OFFLINE_CONTENTS", comment: "Offline DIPUL package: what it covers")
                    )
                }

                if !providerSession.provider.referenceLinks.isEmpty {
                    referencesSection
                }

                // Offline providers gate the rest of the page behind a download; keeping the
                // notice here means it appears only once their data is available.
                textGroup(
                    NSLocalizedString("Legal Notice", comment: "Provider legal disclaimer section title"),
                    NSLocalizedString("PROVIDER_LEGAL_DISCLAIMER", comment: "Legal disclaimer shown on every provider settings page")
                )
            }
        }
        .onChange(of: providerSession.selectedDatasetIDs) { _, _ in
            providersStore.markConfigurationChanged()
        }
        .alert(NSLocalizedString("Download Failed", comment: "Download failed alert title"), isPresented: Binding(
            get: { downloadError != nil },
            set: { if !$0 { downloadError = nil } }
        )) {
            Button(NSLocalizedString("Done", comment: "Done button"), role: .cancel) {}
        } message: {
            if let downloadError {
                Text(downloadError)
            }
        }
        // Pick up a package that changed while this screen was not on screen (a silent background
        // refresh, or a delete performed from another provider's screen for a shared file).
        .onAppear {
            providerSession.refreshPackageSnapshot()
        }
        // A finished download or status check is felt: success, or an error tap when the
        // download failed.
        .sensoryFeedback(trigger: isDownloading) { wasDownloading, isDownloading in
            guard wasDownloading, !isDownloading else { return nil }
            return downloadError == nil ? .success : .error
        }
        .sensoryFeedback(.success, trigger: isRefreshingStatus) { wasRefreshing, isRefreshing in
            wasRefreshing && !isRefreshing
        }
    }

    // MARK: Enablement

    private var enablementFooter: String {
        if providerSession.provider.downloadURL != nil {
            if providerSession.packageSnapshot.isDownloaded {
                return isEnabled
                    ? NSLocalizedString("Offline data package downloaded and ready. You can enable or disable the provider.", comment: "Offline data package ready")
                    : NSLocalizedString("Enable this provider to show status and dataset options.", comment: "Provider disabled footer prompting enablement")
            }
            return NSLocalizedString("Download this provider's data package to view restrictions. The package will be updated automatically when new data is available.", comment: "Offline data download required")
        }
        return isEnabled
            ? NSLocalizedString("Disabled providers do not participate in map rendering or location queries.", comment: "Provider enablement footer")
            : NSLocalizedString("Enable this provider to show status and dataset options.", comment: "Provider disabled footer prompting enablement")
    }

    @ViewBuilder
    private var enablementSection: some View {
        let toggleTitle = NSLocalizedString("Enable Provider", comment: "Provider enable toggle label")

        if providerSession.provider.downloadURL != nil, !providerSession.packageSnapshot.isDownloaded {
            // Nothing to switch on yet: the package comes first.
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    Haptics.tap()
                    downloadOfflineData()
                } label: {
                    if isDownloading {
                        HStack(spacing: 10) {
                            ProgressView().tint(DS.Palette.canvas)
                            Text(NSLocalizedString("Downloading Data...", comment: "Downloading in progress"))
                        }
                    } else {
                        Label(NSLocalizedString("Download Data Package", comment: "Button to download package"), systemImage: "arrow.down")
                    }
                }
                .buttonStyle(.pill)
                .disabled(isDownloading)

                SheetNote(text: enablementFooter)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                CardGroup {
                    // The switch says it all; no explanation underneath.
                    SettingsToggle(title: toggleTitle, isOn: enabledBinding)

                    // Size sits above the destructive action: it describes the package the
                    // delete button acts on.
                    if providerSession.provider.downloadURL != nil, let packageSizeText {
                        ValueRow(
                            title: NSLocalizedString("Data Package Size", comment: "On-disk size of the downloaded data package"),
                            value: packageSizeText
                        )
                    }
                }

                if providerSession.provider.downloadURL != nil, isEnabled {
                    Button(role: .destructive) {
                        Haptics.impact()
                        providerSession.deletePackage()
                        providersStore.setProviderEnabled(providerSession.provider.id, isEnabled: false)
                        Task {
                            // Re-probe so the badge returns to .downloadRequired now the
                            // package is gone, rather than lingering on .available.
                            await providersStore.refreshStatus(for: providerSession.provider.id)
                            providersStore.markConfigurationChanged()
                        }
                    } label: {
                        Label(NSLocalizedString("Delete Data Package", comment: "Button to delete package"), systemImage: "trash")
                    }
                    .buttonStyle(.pill(DS.Palette.card, DS.Verdict.stop))
                }
            }
        }
    }

    // MARK: Status

    private var statusFooter: String {
        if providerSession.provider.downloadURL == nil {
            if let refreshedAt = providerSession.statusSnapshot.refreshedAt {
                return String.localizedStringWithFormat(
                    NSLocalizedString("PROVIDER_STATUS_UPDATED %@", comment: "Provider status row: when the status or data package was last updated, one short line"),
                    Self.shortStamp(refreshedAt)
                )
            }
            return NSLocalizedString("Provider status has not been refreshed yet.", comment: "Provider status not refreshed footer")
        }
        if let lastUpdated = providerSession.packageSnapshot.lastUpdated {
            return String.localizedStringWithFormat(
                NSLocalizedString("PROVIDER_STATUS_UPDATED %@", comment: "Provider status row: when the data package was last updated, one short line"),
                Self.shortStamp(lastUpdated)
            )
        }
        return NSLocalizedString("Data Package has not been downloaded yet.", comment: "Offline data package not downloaded footer")
    }

    /// "18.12., 20:11": short enough for the status row's single line.
    private static func shortStamp(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.twoDigits).hour().minute())
    }

    private var statusSection: some View {
        let status = providerSession.statusSnapshot.providerStatus
        let isOnline = providerSession.provider.downloadURL == nil
        let busy = isOnline ? isRefreshingStatus : isDownloading

        return VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: NSLocalizedString("Provider Status", comment: "Provider status section title"))
            CardGroup {
                Button {
                    isOnline ? refreshStatus() : downloadOfflineData()
                } label: {
                    SettingsRow(title: status.displayTitle, detail: statusFooter) {
                        RowSymbol(name: status.symbolName, color: status.color)
                    } trailing: {
                        if busy {
                            ProgressView()
                        } else {
                            RowChevron(symbol: "arrow.clockwise")
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityHint(isOnline
                    ? NSLocalizedString("Refresh Provider Status", comment: "Refresh provider status button")
                    : NSLocalizedString("Update Now", comment: "Update now button for offline data package"))
            }
        }
    }

    // MARK: Datasets

    @ViewBuilder
    private var datasetSectionsView: some View {
        let sections = datasetSections

        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
            VStack(alignment: .leading, spacing: 10) {
                SheetGroupTitle(text: section.title ?? NSLocalizedString("Provider Datasets", comment: "Provider datasets section title"))
                CardGroup {
                    ForEach(section.datasets) { dataset in
                        ProviderDatasetToggleRow(providerSession: providerSession, dataset: dataset)
                    }
                }
                if index == sections.count - 1 {
                    SheetNote(text: NSLocalizedString("Dataset selection remains editable even when a dataset is temporarily unavailable.", comment: "Provider datasets section footer"))
                }
            }
        }
    }

    // MARK: Text and links

    private func textGroup(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: title)
            SheetNote(text: text)
        }
    }

    private var referencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: NSLocalizedString("Provider References", comment: "Provider references section title"))
            CardGroup {
                ForEach(providerSession.provider.referenceLinks) { link in
                    Link(destination: link.url) {
                        SettingsRow(title: link.title) {
                            RowSymbol(name: "book.closed")
                        } trailing: {
                            RowChevron(symbol: "arrow.up.right")
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func refreshStatus() {
        isRefreshingStatus = true

        Task {
            await providersStore.refreshStatus(for: providerSession.provider.id)
            await MainActor.run {
                isRefreshingStatus = false
            }
        }
    }

    private func downloadOfflineData() {
        isDownloading = true
        downloadError = nil
        
        Task {
            do {
                try await providerSession.downloadPackage()
                // Re-probe status so the freshly downloaded package flips the snapshot from
                // .downloadRequired to .available; otherwise the badge stays stale until the
                // next status-refresh cooldown.
                await providersStore.refreshStatus(for: providerSession.provider.id)
                await MainActor.run {
                    isDownloading = false
                    providersStore.setProviderEnabled(providerSession.provider.id, isEnabled: true)
                    providersStore.markConfigurationChanged()
                }
            } catch {
                await MainActor.run {
                    isDownloading = false
                    downloadError = error.localizedDescription
                }
            }
        }
    }
}

private struct ProviderDatasetToggleRow: View {
    @ObservedObject var providerSession: ProviderSession
    let dataset: ProviderDataset

    private var status: ProviderAvailabilityStatus {
        providerSession.statusSnapshot.status(for: dataset.id)
    }

    // Only surface a status caption when there is something to flag — a healthy or
    // not-yet-checked dataset just shows its name, avoiding a wall of "Available".
    private var statusCaption: String? {
        switch status {
        case .available, .unknown:
            return nil
        case .degraded, .unavailable, .downloadRequired:
            return status.displayTitle
        }
    }

    var body: some View {
        SettingsToggle(
            title: dataset.presentation.title,
            detail: statusCaption,
            detailDot: statusCaption == nil ? nil : status.color,
            isOn: Binding(
                get: { providerSession.selectedDatasetIDs.contains(dataset.id) },
                set: { providerSession.setDatasetSelected(dataset.id, isSelected: $0) }
            )
        )
    }
}

struct ProviderSummaryRow: View {
    @ObservedObject var providerSession: ProviderSession
    let isEnabled: Bool

    var body: some View {
        SettingsRow(title: providerSession.provider.displayName, detail: summaryTitle) {
            RowSymbol(
                name: providerSession.provider.downloadURL == nil ? "antenna.radiowaves.left.and.right" : "arrow.down.circle",
                color: isEnabled ? DS.Palette.ink : DS.Palette.muted
            )
        } trailing: {
            StatusDotChevron(color: summaryColor)
        }
    }

    private var summaryTitle: String {
        if isEnabled {
            return providerSession.statusSnapshot.providerStatus.displayTitle
        }

        return NSLocalizedString("Disabled", comment: "Provider disabled status")
    }

    private var summaryColor: Color {
        if isEnabled {
            return providerSession.statusSnapshot.providerStatus.color
        }

        return DS.Palette.muted
    }
}

extension ProviderAvailabilityStatus {
    var displayTitle: String {
        switch self {
        case .unknown:
            return NSLocalizedString("Unknown", comment: "Provider availability unknown")
        case .available:
            return NSLocalizedString("Available", comment: "Provider availability available")
        case .degraded:
            return NSLocalizedString("Degraded", comment: "Provider availability degraded")
        case .unavailable:
            return NSLocalizedString("Unavailable", comment: "Provider availability unavailable")
        case .downloadRequired:
            return NSLocalizedString("Download Required", comment: "Provider availability download required")
        }
    }

    var symbolName: String {
        switch self {
        case .unknown:
            return "questionmark.circle"
        case .available:
            return "checkmark.circle.fill"
        case .degraded:
            return "exclamationmark.triangle.fill"
        case .unavailable:
            return "xmark.octagon.fill"
        case .downloadRequired:
            return "arrow.down.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .unknown:
            return DS.Palette.muted
        case .available:
            return DS.Verdict.good
        case .degraded:
            return DS.Verdict.caution
        case .unavailable:
            return DS.Verdict.stop
        case .downloadRequired:
            return DS.Verdict.caution
        }
    }
}

#Preview {
    NavigationStack {
        ProviderDetailView(providerSession: ProviderSession(provider: DIPULProvider(), normalizer: DIPULZoneNormalizer(), autoRefreshStatus: false))
            .environmentObject(ProvidersStore(registrations: BuiltInProviders.all))
    }
}
