import SwiftUI
import RoweCore

/// In-app software updater control rendered inside Settings > About.
/// Matches Rowe's Liquid Glass cards, typography, tabular digits, and accent bar styling.
struct MacAppUpdaterCard: View {
    @RoweMacReducedMotion private var macMotionReduced
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.roweAccentColor) private var roweAccentColor
    @Bindable var store: WorkspaceStore
    private let updater = MacAppUpdater.shared

    private var accent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch updater.state {
            case .idle:
                idleRow(checkedAt: updater.lastCheckedAt, verifiedUpToDate: false)

            case .upToDate(let checkedAt):
                idleRow(checkedAt: checkedAt, verifiedUpToDate: true)

            case .checking:
                checkingRow

            case .available(let info):
                availableView(info: info)

            case .downloading(let info, let downloadedBytes, let totalBytes, let detail):
                downloadingView(info: info, downloadedBytes: downloadedBytes, totalBytes: totalBytes, detail: detail)

            case .applying(let info, let detail, let progress):
                applyingView(info: info, detail: detail, progress: progress)

            case .readyToRelaunch(let info, _):
                readyToRelaunchView(info: info)

            case .error(let message):
                errorView(message: message)
            }
        }
        .animation(macMotionReduced ? nil : .easeInOut(duration: 0.2), value: updater.state)
    }

    // MARK: - States

    private func idleRow(checkedAt: Date?, verifiedUpToDate: Bool) -> some View {
        HStack(spacing: 12) {
            RoweIcon(verifiedUpToDate ? "checkmark.circle.fill" : "arrow.down.circle", size: 15, weight: .medium)
                .foregroundStyle(verifiedUpToDate ? Color.green : Color.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(verifiedUpToDate ? "Rowe is Up to Date" : "Software Updates")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)

                Text(idleSubtitle(checkedAt: checkedAt, verifiedUpToDate: verifiedUpToDate))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 12)

            GlassPillButton("Check for Updates", systemImage: "arrow.clockwise") {
                RoweMascotReactionBus.shared.reactSettingAction("Checking updates")
                updater.checkForUpdates(userInitiated: true)
            }
        }
    }

    private var checkingRow: some View {
        HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
                .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text("Checking for Updates…")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                Text("Querying GitHub Releases for newer macOS builds")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            GlassPillButton("Cancel", systemImage: "xmark") {
                updater.cancelDownload()
            }
        }
    }

    private func availableView(info: MacUpdateReleaseInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RoweIcon("arrow.down.circle.fill", size: 16, weight: .medium)
                    .foregroundStyle(accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Rowe \(info.version) Available")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text("v\(updater.currentVersion) → v\(info.version)")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }

                    HStack(spacing: 6) {
                        Text(info.strategy.shortBadgeText)
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.11)))

                        if let savings = info.strategy.savingsDescription {
                            Text(savings)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 12)

                GlassPillButton("Update", systemImage: "arrow.down.circle", tint: accent) {
                    RoweMascotReactionBus.shared.reactSettingAction("Downloading \(info.version)")
                    updater.startDownloadAndStage()
                }
            }

            if !info.releaseNotes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(info.releaseNotes)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Link(destination: info.releaseURL) {
                            HStack(spacing: 4) {
                                Text("Release notes on GitHub")
                                RoweIcon("arrow.up.right", size: 10, weight: .semibold)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)

                        if let published = info.publishedAt {
                            Text("· \(published.formatted(.relative(presentation: .named)))")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
        }
    }

    private func downloadingView(
        info: MacUpdateReleaseInfo,
        downloadedBytes: Int64,
        totalBytes: Int64,
        detail: String
    ) -> some View {
        let fraction = totalBytes > 0 ? min(1.0, max(0.0, Double(downloadedBytes) / Double(totalBytes))) : 0.0
        let pct = Int(round(fraction * 100))
        let doneStr = ByteCountFormatter.string(fromByteCount: downloadedBytes, countStyle: .file)
        let totalStr = ByteCountFormatter.string(fromByteCount: max(totalBytes, downloadedBytes), countStyle: .file)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                RoweIcon("arrow.down.circle", size: 15, weight: .medium)
                    .foregroundStyle(accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Updating to Rowe \(info.version)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                GlassPillButton("Cancel", systemImage: "xmark") {
                    updater.cancelDownload()
                }
            }

            progressBar(fraction: fraction)

            HStack {
                Text(info.strategy.shortBadgeText)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("\(doneStr) / \(totalStr) · \(pct)%")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func applyingView(info: MacUpdateReleaseInfo, detail: String, progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Preparing Rowe \(info.version)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            progressBar(fraction: min(1.0, max(0.05, progress)))
        }
    }

    private func readyToRelaunchView(info: MacUpdateReleaseInfo) -> some View {
        HStack(spacing: 12) {
            RoweIcon("sparkles", size: 15, weight: .semibold)
                .foregroundStyle(accent)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text("Rowe \(info.version) Ready to Install")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Verified and staged. Relaunch Rowe to finish updating.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            GlassPillButton("Relaunch Now", systemImage: "arrow.clockwise", tint: accent) {
                updater.presentRelaunchPrompt()
            }
        }
    }

    private func errorView(message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RoweIcon("exclamationmark.triangle.fill", size: 15, weight: .medium)
                .foregroundStyle(.orange)
                .frame(width: 20)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text("Update Failed")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            GlassPillButton("Try Again", systemImage: "arrow.clockwise") {
                updater.checkForUpdates(userInitiated: true)
            }
        }
    }

    private func progressBar(fraction: Double) -> some View {
        GeometryReader { geo in
            let clamped = CGFloat(min(1.0, max(0.0, fraction)))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(accent)
                    .frame(width: max(6, geo.size.width * clamped))
                    .animation(macMotionReduced ? nil : .easeOut(duration: 0.16), value: clamped)
            }
        }
        .frame(height: 7)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func idleSubtitle(checkedAt: Date?, verifiedUpToDate: Bool) -> String {
        let base = "Running Rowe \(updater.currentVersion) (Build \(updater.currentBuild))"
        guard let checkedAt else {
            return "\(base) · GitHub Releases"
        }
        let rel = checkedAt.formatted(.relative(presentation: .named))
        return verifiedUpToDate ? "\(base) · Checked \(rel)" : "\(base) · Last checked \(rel)"
    }
}

/// Modal prompt presented once an update has been downloaded, patched, and verified,
/// inviting the user to save and relaunch Rowe cleanly.
struct MacUpdateRelaunchSheet: View {
    @RoweMacReducedMotion private var macMotionReduced
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: WorkspaceStore
    private let updater = MacAppUpdater.shared

    private var accent: Color {
        Color(hex: store.settings.accentColor.resolvedHex(isDark: colorScheme == .dark))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                RoweIsometricArtwork(kind: .welcome, size: 54, isPaused: macMotionReduced)

                VStack(alignment: .leading, spacing: 4) {
                    if case .readyToRelaunch(let info, _) = updater.state {
                        Text("Rowe \(info.version) is Ready")
                            .font(.system(size: 17, weight: .bold))
                        HStack(spacing: 6) {
                            Text("v\(updater.currentVersion) → v\(info.version)")
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            if let savings = info.strategy.savingsDescription {
                                Text("· \(savings)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(accent)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        Text("Update Ready to Install")
                            .font(.system(size: 17, weight: .bold))
                    }
                }
            }

            Text("The update has been verified and staged. Relaunch Rowe to finish installing — your open documents and tasks will be saved automatically.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if case .readyToRelaunch(let info, _) = updater.state, !info.releaseNotes.isEmpty {
                ScrollView {
                    Text(info.releaseNotes)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 96)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }

            if let errorMessage = updater.relaunchErrorMessage {
                HStack(alignment: .top, spacing: 8) {
                    RoweIcon("exclamationmark.triangle.fill", size: 13, weight: .medium)
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Button("Later") {
                    HapticsManager.shared.tap()
                    updater.dismissRelaunchPrompt()
                    dismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 54, minHeight: 34)
                .contentShape(Rectangle())
                .disabled(updater.isInstallingRelaunch)

                Spacer()

                GlassPillButton(
                    updater.isInstallingRelaunch ? "Saving & Relaunching…" : "Relaunch Now",
                    systemImage: "arrow.clockwise",
                    tint: accent
                ) {
                    Task {
                        await updater.relaunchToApplyUpdate(store: store)
                    }
                }
                .disabled(updater.isInstallingRelaunch)
            }
        }
        .padding(24)
        .frame(width: 430)
        .interactiveDismissDisabled(updater.isInstallingRelaunch)
    }
}
