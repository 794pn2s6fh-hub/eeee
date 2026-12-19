import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct IconThemesView: View {
    @EnvironmentObject private var vehicleManager: VehicleManager
    @StateObject private var model = VehicleIconThemeModel()
    @State private var showingZIPImporter = false
    @State private var searchText = ""

    private let deleteColor = Color(red: 233.0 / 255.0, green: 81.0 / 255.0, blue: 81.0 / 255.0)

    // Samae only presents themes that can target apps installed on this device.
    // Keep staged ZIP entries for Apply, but do not show icons for absent apps.
    private var visiblePendingItems: [VehiclePendingIcon] {
        let installed = Set(model.installedBundleIDs.map { $0.lowercased() })
        let hasInstalledSnapshot = !installed.isEmpty
        let skipped = Set(VehicleIconThemeStore.themeSkippedBundleIDs.map { $0.lowercased() })
        return model.pendingItems.filter { item in
            (!hasInstalledSnapshot || installed.contains(item.bundleID.lowercased())) &&
            !skipped.contains(item.bundleID.lowercased()) &&
            matchesSearch(item.title, bundleID: item.bundleID)
        }
    }

    private var visibleRecords: [VehicleThemedIconRecord] {
        model.records.filter { matchesSearch($0.title, bundleID: $0.bundleID) }
    }

    private var pendingBundleIDs: Set<String> {
        Set(visiblePendingItems.map { $0.bundleID.lowercased() })
    }

    private var hasVisibleApps: Bool {
        !visiblePendingItems.isEmpty || !visibleRecords.filter { !pendingBundleIDs.contains($0.bundleID.lowercased()) }.isEmpty
    }

    private func matchesSearch(_ title: String, bundleID: String) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || title.localizedCaseInsensitiveContains(query) || bundleID.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        List {
            if model.isEmpty {
                // The empty card belongs to the Saved section. Do not show it
                // for an empty search result: an active query must stay blank.
                if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section {
                        VehicleEmptyAlert(
                            title: "No imported themes!",
                            text: "Import .zip with your icons to apply icon themes."
                        )
                    } header: {
                        HeaderLabel("Saved", symbol: "icloud.and.arrow.down")
                    }
                }
            } else if hasVisibleApps {
                Section {
                    ForEach(visiblePendingItems) { item in
                        iconRow(
                            title: item.title,
                            bundleID: item.bundleID,
                            imageData: VehicleIconThemeStore.shared.pendingPNG(for: item)
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                Task { await deletePending(item) }
                            }
                            .tint(deleteColor)
                        }
                    }

                    ForEach(visibleRecords.filter { !pendingBundleIDs.contains($0.bundleID.lowercased()) }) { record in
                        iconRow(
                            title: record.title,
                            bundleID: record.bundleID,
                            imageData: VehicleIconThemeStore.shared.thumbnailData(for: record)
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                Task { await deleteApplied(record) }
                            }
                            .tint(deleteColor)
                        }
                    }
                } header: {
                    HeaderLabel("Saved", symbol: "icloud.and.arrow.down")
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        .navigationTitle("Icons")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ControlGroup {
                    Button {
                        showingZIPImporter = true
                    } label: {
                        Image(systemName: "arrow.down.to.line")
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(Color(uiColor: .label))
                    }
                    .tint(Color(uiColor: .label))
                    .accessibilityLabel("Import icon theme ZIP")

                    Button {
                        resetIconThemes()
                    } label: {
                        Image(systemName: "arrow.circlepath")
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(Color(uiColor: .label))
                    }
                    .tint(Color(uiColor: .label))
                    .disabled(model.isBusy || model.isLoading || model.isEmpty)
                    .accessibilityLabel("Reset icon themes")
                }
                .tint(Color(uiColor: .label))
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    applyIconThemes()
                } label: {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isBusy || model.pendingItems.isEmpty)
                .accessibilityLabel("Apply icon themes")
            }
        }
        .fileImporter(
            isPresented: $showingZIPImporter,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            importZIP(result)
        }
        .task {
            await model.refresh()
        }
    }

    private func iconRow(title: String, bundleID: String, imageData: Data?) -> some View {
        HStack(spacing: 12) {
            VehicleIconThemeThumbnail(data: imageData)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(bundleID)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func importZIP(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else {
                VehicleAlertPresenter.shared.showOK(
                    title: "Failed to import icon themes!",
                    message: "No ZIP file was selected."
                )
                return
            }

            // Keep the document picker's security-scoped access alive until
            // the archive has been fully read and staged by the repository.
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            Task { @MainActor in
                defer {
                    if didStartAccessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                let outcome = await model.importArchive(url)
                if case .failure(let error) = outcome {
                    VehicleAlertPresenter.shared.showOK(
                        title: "Failed to import icon themes!",
                        message: error.localizedDescription
                    )
                }
            }
        case .failure(let error):
            VehicleAlertPresenter.shared.showOK(
                title: "Failed to import icon themes!",
                message: error.localizedDescription
            )
        }
    }

    private func applyIconThemes() {
        Task { @MainActor in
            let outcome = await model.applyPending()
            switch outcome {
            case .success:
                VehicleAlertPresenter.shared.showCancelAndRespringPrompt(
                    title: "Successfully applied icon themes!",
                    message: "Respring your device to take applied changes.",
                    onRespring: { vehicleManager.shouldRespring = true }
                )
            case .failure(let error):
                print("(icons) apply failed: \(error.localizedDescription)")
                VehicleAlertPresenter.shared.showOK(
                    title: "Failed to apply icon themes!",
                    message: "Check logs for more info.\n\(error.localizedDescription)"
                )
            }
        }
    }

    private func resetIconThemes() {
        Task { @MainActor in
            let outcome = await model.resetAll()
            switch outcome {
            case .success:
                VehicleAlertPresenter.shared.showCancelAndRespringPrompt(
                    title: "Successfully reseted icon themes!",
                    message: "Respring your device to take changes.",
                    onRespring: { vehicleManager.shouldRespring = true }
                )
            case .failure(let error):
                print("(icons) reset failed: \(error.localizedDescription)")
                VehicleAlertPresenter.shared.showOK(
                    title: "Failed to reset icon themes!",
                    message: "Check logs for more info.\n\(error.localizedDescription)"
                )
            }
        }
    }

    private func deletePending(_ item: VehiclePendingIcon) async {
        let outcome = await model.deletePending(item)
        if case .failure(let error) = outcome {
            VehicleAlertPresenter.shared.showOK(
                title: "Failed to delete icon theme!",
                message: error.localizedDescription
            )
        }
    }

    private func deleteApplied(_ record: VehicleThemedIconRecord) async {
        let outcome = await model.deleteApplied(record)
        switch outcome {
        case .success:
            // Per-icon Delete restores the original icon silently, matching Samae's row action.
            break
        case .failure(let error):
            VehicleAlertPresenter.shared.showOK(
                title: "Failed to delete icon theme!",
                message: "Check logs for more info.\n\(error.localizedDescription)"
            )
        }
    }
}

private struct VehicleIconThemeThumbnail: View {
    let data: Data?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "app")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
