//
//  OfflineMapsSettingsView.swift
//  safeFLY
//
//  Settings subpage for managing offline map areas: lists downloaded packs with
//  storage info, shows active downloads, and lets the user delete saved areas.
//

import SwiftUI

struct OfflineMapsSettingsView: View {
    @EnvironmentObject private var offlineMapStore: OfflineMapStore

    @State private var packToDelete: OfflineMapPack?
    @State private var showDeleteAlert = false

    private var storageText: String {
        ByteCountFormatter.string(fromByteCount: offlineMapStore.totalStorageBytes, countStyle: .file)
    }

    var body: some View {
        SheetPage(
            title: NSLocalizedString("Offline Maps", comment: "Offline maps settings title"),
            detail: offlineMapStore.packs.isEmpty
                ? NSLocalizedString("No Downloaded Areas", comment: "No downloaded areas placeholder")
                : storageText
        ) {
            storageSummarySection

            if let activeDownload = offlineMapStore.activeDownload {
                activeDownloadSection(activeDownload)
            }

            downloadedAreasSection
        }
        .onAppear {
            offlineMapStore.loadPacks()
        }
        .alert(
            NSLocalizedString("Delete Area", comment: "Delete area alert title"),
            isPresented: $showDeleteAlert
        ) {
            Button(NSLocalizedString("Cancel", comment: "Cancel button"), role: .cancel) {
                packToDelete = nil
            }
            Button(NSLocalizedString("Delete", comment: "Delete button"), role: .destructive) {
                if let pack = packToDelete {
                    Haptics.impact()
                    offlineMapStore.deletePack(pack)
                    packToDelete = nil
                }
            }
        } message: {
            Text(NSLocalizedString("DELETE_AREA_CONFIRMATION", comment: "Delete area confirmation message"))
        }
    }

    // MARK: - Sections

    private var storageSummarySection: some View {
        CardGroup {
            ValueRow(title: NSLocalizedString("Storage Used", comment: "Storage used label"), value: storageText)
            ValueRow(title: NSLocalizedString("Downloaded Areas", comment: "Downloaded areas count label"), value: "\(offlineMapStore.packs.count)")
        }
    }

    private func activeDownloadSection(_ download: ActiveDownload) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: NSLocalizedString("Active Download", comment: "Active download section header"))

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(download.name)
                        .font(.dsCardTitle)
                        .foregroundStyle(DS.Palette.ink)
                    Spacer()
                    Text("\(Int(download.progress * 100))%")
                        .font(.dsLabel.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.ink)
                }

                ProgressView(value: download.progress)
                    .tint(DS.Palette.ink)

                Text("\(download.completedResources) / \(download.expectedResources)")
                    .font(.dsCaption)
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.secondaryInk)
            }
            .padding(DS.Space.card)
            .dsCard()

            Button(role: .destructive) {
                Haptics.impact()
                offlineMapStore.cancelActiveDownload()
            } label: {
                Text(NSLocalizedString("Cancel Download", comment: "Cancel download button"))
            }
            .buttonStyle(.pill(DS.Palette.card, DS.Verdict.stop))
        }
    }

    private var downloadedAreasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetGroupTitle(text: NSLocalizedString("Downloaded Areas", comment: "Downloaded areas section header"))

            if offlineMapStore.packs.isEmpty {
                Text(NSLocalizedString("No Downloaded Areas", comment: "No downloaded areas placeholder"))
                    .font(.dsBody)
                    .foregroundStyle(DS.Palette.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Space.card)
                    .dsCard()
            } else {
                CardGroup {
                    ForEach(offlineMapStore.packs) { pack in
                        SettingsRow(
                            title: pack.name,
                            // Short date and size: one line, like the provider status.
                            detail: "\(pack.createdAt.formatted(date: .numeric, time: .omitted)) · \(ByteCountFormatter.string(fromByteCount: pack.sizeBytes, countStyle: .file))",
                            compact: true
                        ) {
                            RowSymbol(name: "map")
                        } trailing: {
                            Button {
                                Haptics.tap()
                                packToDelete = pack
                                showDeleteAlert = true
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(DS.Verdict.stop)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(NSLocalizedString("Delete", comment: "Delete swipe action"))
                        }
                    }
                }
            }

            // Plain informative note rather than its own card: it explains what offline
            // covers, it is not a setting.
            SheetNote(text: NSLocalizedString("OFFLINE_MAPS_INFO_FOOTER", comment: "Offline maps info footer"))
        }
    }
}

#Preview {
    NavigationStack {
        OfflineMapsSettingsView()
            .environmentObject(OfflineMapStore())
    }
}
