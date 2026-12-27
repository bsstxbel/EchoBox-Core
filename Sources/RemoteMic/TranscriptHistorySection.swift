import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct TranscriptApplicationSummary: Identifiable {
    let id: String
    let name: String
    let bundleIdentifier: String
    let count: Int
    let latestEndedAt: Date
}

struct TranscriptDayGroup: Identifiable {
    let id: String
    let entries: [TranscriptHistoryEntry]
}

enum TranscriptTimelineItem: Identifiable {
    case dayHeader(TranscriptDayGroup)
    case entry(TranscriptHistoryEntry, isLast: Bool)

    var id: String {
        switch self {
        case let .dayHeader(group):
            return "day-\(group.id)"
        case let .entry(entry, _):
            return "entry-\(entry.id.uuidString)"
        }
    }
}

enum TranscriptHistoryEntry: Identifiable {
    case transcript(TranscriptRecord)
    case recording(RecordingAssetManifest)

    var id: UUID {
        switch self {
        case let .transcript(record): return record.sessionID
        case let .recording(asset): return asset.sessionID
        }
    }

    var endedAt: Date {
        switch self {
        case let .transcript(record): return record.endedAt
        case let .recording(asset): return asset.endedAt
        }
    }

    var localDateKey: String {
        switch self {
        case let .transcript(record): return record.localDateKey
        case let .recording(asset): return asset.localDateKey
        }
    }

    var timeZoneIdentifier: String {
        switch self {
        case let .transcript(record): return record.timeZoneIdentifier
        case let .recording(asset): return asset.timeZoneIdentifier
        }
    }
}

enum TranscriptHistoryPresentationPolicy {
    static let recentWindow: TimeInterval = 7 * 24 * 60 * 60

    static func dayGroups(
        records: [TranscriptRecord],
        assets: [RecordingAssetManifest],
        applicationKey: String?,
        now: Date
    ) -> [TranscriptDayGroup] {
        let transcriptSessionIDs = Set(records.map(\.sessionID))
        let entries = visibleRecords(records, applicationKey: applicationKey, now: now)
            .map(TranscriptHistoryEntry.transcript)
            + visibleAssets(assets, applicationKey: applicationKey, now: now)
                .filter { !transcriptSessionIDs.contains($0.sessionID) }
                .map(TranscriptHistoryEntry.recording)
        return Dictionary(grouping: entries, by: \.localDateKey)
            .map { key, entries in
                TranscriptDayGroup(id: key, entries: entries.sorted {
                    if $0.endedAt == $1.endedAt { return $0.id.uuidString < $1.id.uuidString }
                    return $0.endedAt > $1.endedAt
                })
            }
            .sorted { $0.id > $1.id }
    }

    static func visibleRecords(
        _ records: [TranscriptRecord],
        applicationKey: String?,
        now: Date
    ) -> [TranscriptRecord] {
        let scoped = applicationKey.map { key in
            records.filter { $0.applicationKey == key }
        } ?? records.filter { $0.endedAt >= now.addingTimeInterval(-recentWindow) }
        return scoped.sorted { $0.endedAt > $1.endedAt }
    }

    static func visibleAssets(
        _ assets: [RecordingAssetManifest],
        applicationKey: String?,
        now: Date
    ) -> [RecordingAssetManifest] {
        let scoped = applicationKey.map { key in
            assets.filter { ($0.applicationKey ?? "__unknown__") == key }
        } ?? assets.filter { $0.endedAt >= now.addingTimeInterval(-recentWindow) }
        return scoped.sorted { $0.endedAt > $1.endedAt }
    }

    /// 日期头和记录行必须同为 LazyVStack 的直接子项，否则展开日会一次性创建所有记录行。
    static func timelineItems(
        for groups: [TranscriptDayGroup],
        expandedDayKeys: Set<String>
    ) -> [TranscriptTimelineItem] {
        groups.flatMap { group in
            var items: [TranscriptTimelineItem] = [.dayHeader(group)]
            guard expandedDayKeys.contains(group.id) else { return items }
            items.append(contentsOf: group.entries.enumerated().map { index, entry in
                .entry(entry, isLast: index == group.entries.count - 1)
            })
            return items
        }
    }
}

private enum TranscriptHistoryConfirmation: Identifiable {
    case record(TranscriptRecord)
    case entry(TranscriptRecord, recording: RecordingAssetManifest)
    case recording(RecordingAssetManifest)
    case removeAllowedApplication(
        applicationKey: String,
        bundleIdentifier: String,
        name: String
    )
    case addAllowedApplication
    case all

    var id: String {
        switch self {
        case let .record(record): return "record-\(record.id.uuidString)"
        case let .entry(record, _): return "entry-\(record.id.uuidString)"
        case let .recording(asset): return "recording-\(asset.id.uuidString)"
        case let .removeAllowedApplication(applicationKey, bundleIdentifier, _):
            return "remove-allowed-\(applicationKey)-\(bundleIdentifier)"
        case .addAllowedApplication: return "add-allowed-application"
        case .all: return "all"
        }
    }
}

struct TranscriptHistorySection: View {
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @EnvironmentObject private var localization: LocalizationStore

    @State private var selectedApplicationKey: String?
    @State private var isApplicationSwitcherExpanded = false
    @State private var expandedDayKeys: Set<String> = []
    @State private var copiedRecordID: UUID?
    @State private var confirmationRequest: TranscriptHistoryConfirmation?
    @State private var lastDisplayDiagnosticSignature: String?
    @State private var allowedAppsPickerDelegate = TranscriptAllowedAppsPickerDelegate()

    private var accessPolicy: TranscriptAccessPolicy {
        settings.transcriptAccessPolicy
    }

    private var allowedBundleIdentifiers: [String] {
        if settings.restrictTranscriptApps { return settings.localTranscriptAllowedBundleIdentifiers }
        return Set(model.transcriptRecords.map(\.bundleIdentifier) +
            model.recordingAssets.compactMap(\.bundleIdentifier)).sorted()
    }

    private var filteredRecords: [TranscriptRecord] {
        guard accessPolicy.isEnabled else { return [] }
        return model.transcriptRecords.filter {
            accessPolicy.isAllowed(bundleIdentifier: $0.bundleIdentifier) &&
                (query.isEmpty || $0.originalTranscript.localizedCaseInsensitiveContains(query) ||
                    $0.applicationName.localizedCaseInsensitiveContains(query))
        }
    }

    private var filteredAssets: [RecordingAssetManifest] {
        guard accessPolicy.isEnabled else { return [] }
        let matches = query.isEmpty ? Set<UUID>() : Set(filteredRecords.map(\.sessionID))
        return model.recordingAssets.filter { asset in
            guard let bundleIdentifier = asset.bundleIdentifier else { return false }
            return accessPolicy.isAllowed(bundleIdentifier: bundleIdentifier) &&
                (query.isEmpty || matches.contains(asset.sessionID) ||
                    asset.applicationName?.localizedCaseInsensitiveContains(query) == true)
        }
    }

    private var recordingAssetsBySessionID: [UUID: RecordingAssetManifest] {
        Dictionary(
            filteredAssets.map { ($0.sessionID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private var presentationNow: Date { Date() }

    private var applications: [TranscriptApplicationSummary] {
        let groupedRecords = Dictionary(grouping: filteredRecords, by: \.bundleIdentifier)
        let groupedAssets = Dictionary(grouping: filteredAssets, by: { $0.bundleIdentifier ?? "" })
        return allowedBundleIdentifiers.map { bundleIdentifier in
            let records = groupedRecords[bundleIdentifier] ?? []
            let assets = groupedAssets[bundleIdentifier] ?? []
            let applicationKey = records.first?.applicationKey
                ?? assets.first?.applicationKey
                ?? TranscriptArchiveStore.applicationKey(
                    bundleIdentifier: bundleIdentifier,
                    applicationName: ""
                )
            return TranscriptApplicationSummary(
                id: applicationKey,
                name: allowedApplicationDisplayName(bundleIdentifier),
                bundleIdentifier: bundleIdentifier,
                count: Set(records.map(\.sessionID) + assets.map(\.sessionID)).count,
                latestEndedAt: max(
                    records.map(\.endedAt).max() ?? .distantPast,
                    assets.map(\.endedAt).max() ?? .distantPast
                )
            )
        }
        .sorted {
            if $0.latestEndedAt == $1.latestEndedAt {
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            return $0.latestEndedAt > $1.latestEndedAt
        }
    }

    private var activeApplicationKey: String? {
        guard let selectedApplicationKey,
              applications.contains(where: { $0.id == selectedApplicationKey })
        else { return nil }
        return selectedApplicationKey
    }

    private var selectedApplication: TranscriptApplicationSummary? {
        guard let activeApplicationKey else { return nil }
        return applications.first { $0.id == activeApplicationKey }
    }

    private var dayGroups: [TranscriptDayGroup] {
        TranscriptHistoryPresentationPolicy.dayGroups(
            records: filteredRecords,
            assets: filteredAssets,
            applicationKey: activeApplicationKey,
            now: query.isEmpty ? presentationNow : .distantPast
        )
    }

    private var visibleTotalEntryCount: Int {
        Set(
            TranscriptHistoryPresentationPolicy.visibleRecords(
                filteredRecords,
                applicationKey: nil,
                now: query.isEmpty ? presentationNow : .distantPast
            ).map(\.sessionID)
                + TranscriptHistoryPresentationPolicy.visibleAssets(
                    filteredAssets,
                    applicationKey: nil,
                    now: query.isEmpty ? presentationNow : .distantPast
                ).map(\.sessionID)
        ).count
    }

    @State private var query = ""
    @State private var libraryOpen = false

    private var storageSize: String {
        let bytes = model.recordingAssets.reduce(Int64(0)) { $0 + $1.byteCount }
            + model.transcriptRecords.reduce(Int64(0)) { $0 + Int64($1.originalTranscript.utf8.count) }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func setRetention(_ days: Int) {
        if days > 0 {
            let alert = NSAlert()
            alert.messageText = String(format: localization.text("echo.history.confirm"), days)
            alert.informativeText = localization.text("echo.history.warning")
            alert.addButton(withTitle: localization.text("echo.history.cancel"))
            alert.addButton(withTitle: localization.text("echo.history.apply"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        settings.historyDays = days
    }

    private var tools: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Toggle("echo.history.scope", isOn: $settings.restrictTranscriptApps)
                        .toggleStyle(.switch)
                    Spacer()
                    Picker("echo.history.retention", selection: Binding(
                        get: { settings.historyDays }, set: setRetention
                    )) {
                        Text("echo.history.forever").tag(0)
                        ForEach([7, 30, 90], id: \.self) { days in
                            Text(String(format: localization.text("echo.history.days"), days)).tag(days)
                        }
                    }.fixedSize()
                }
                if settings.localTranscriptHistoryEnabled {
                    HStack {
                        Button { libraryOpen = true } label: {
                            Label("echo.library.open", systemImage: "books.vertical")
                        }.disabled(!accessPolicy.isEnabled)
                        TextField("echo.history.search", text: $query)
                            .textFieldStyle(.roundedBorder)
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.plain)
                            Text("\(visibleTotalEntryCount)").monospacedDigit()
                        }
                        Text(String(format: localization.text("echo.history.storage"), storageSize))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            tools
            if !settings.localTranscriptHistoryEnabled {
                GlassPanel {
                    offState
                }
            } else if settings.restrictTranscriptApps && allowedBundleIdentifiers.isEmpty {
                GlassPanel {
                    emptyAllowedApplicationsState
                }
                deleteAllRow
            } else {
                if filteredRecords.isEmpty && filteredAssets.isEmpty {
                    applicationManagementPanel
                    GlassPanel {
                        emptyState
                    }
                } else {
                    historyContent
                }

                deleteAllRow
            }
            TranscriptAgentAccessSection(appIDs: allowedBundleIdentifiers.filter { !$0.isEmpty })
        }
        .onAppear {
            model.refreshTranscriptRecords()
            model.refreshRecordingAssets()
            normalizeSelection()
            normalizeExpandedDays()
            logDisplayDiagnostics()
        }
        .compatibilityOnChange(of: query) { _ in
            selectedApplicationKey = nil
            resetExpandedDays()
        }
        .compatibilityOnChange(of: applications.map(\.id)) { _ in
            normalizeSelection()
            logDisplayDiagnostics()
        }
        .compatibilityOnChange(of: activeApplicationKey) { _ in
            resetExpandedDays()
            logDisplayDiagnostics()
        }
        .compatibilityOnChange(of: settings.localTranscriptAllowedBundleIdentifiers) { _ in
            normalizeSelection()
            resetExpandedDays()
            logDisplayDiagnostics()
        }
        .compatibilityOnChange(of: settings.localTranscriptHistoryEnabled) { _ in
            normalizeSelection()
            resetExpandedDays()
            logDisplayDiagnostics()
        }
        .compatibilityOnChange(of: model.transcriptRecords.count) { _ in
            normalizeExpandedDays()
            logDisplayDiagnostics()
        }
        .compatibilityOnChange(of: dayGroups.map(\.id)) { _ in
            normalizeExpandedDays()
            logDisplayDiagnostics()
        }
        .compatibilityOnChange(of: expandedDayKeys) { _ in
            logDisplayDiagnostics()
        }
        .sheet(isPresented: $libraryOpen) {
            EchoLibraryView(model: model, settings: settings)
        }
        .alert(item: $confirmationRequest, content: confirmationAlert)
    }

    private var offState: some View {
        VStack(spacing: 8) {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("statistics.transcripts.disabled_title")
                .font(.system(size: 14, weight: .semibold))
            Text("statistics.transcripts.disabled_detail")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .padding(.horizontal, 22)
    }

    private var emptyAllowedApplicationsState: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus.rectangle.on.rectangle")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("statistics.transcripts.allowed_apps.empty_title")
                .font(.system(size: 14, weight: .semibold))
            Text("statistics.transcripts.allowed_apps.empty_detail")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                confirmationRequest = .addAllowedApplication
            } label: {
                Label(
                    "statistics.transcripts.allowed_apps.add",
                    systemImage: "plus"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.regular)
            Text("statistics.transcripts.allowed_apps.empty_warning")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .padding(.horizontal, 22)
    }

    private var applicationManagementPanel: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.restrictTranscriptApps ? LocalizedStringKey("statistics.transcripts.allowed_apps.title") : LocalizedStringKey("echo.history.apps"))
                            .font(.system(size: 15, weight: .semibold))
                        Text(
                            String(
                                format: localization.text(
                                    "statistics.transcripts.allowed_apps.count"
                                ),
                                locale: localization.locale,
                                localizedCount(allowedBundleIdentifiers.count)
                            )
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 16)
                    if settings.restrictTranscriptApps {
                        Button {
                            confirmationRequest = .addAllowedApplication
                        } label: {
                            Label(
                                "statistics.transcripts.allowed_apps.add",
                                systemImage: "plus"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.small)
                        .fixedSize()
                    }
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isApplicationSwitcherExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(isApplicationSwitcherExpanded
                                ? "statistics.transcripts.collapse_applications"
                                : "statistics.transcripts.expand_applications")
                            Image(systemName: isApplicationSwitcherExpanded
                                ? "chevron.up"
                                : "chevron.down")
                        }
                        .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .fixedSize()
                }

                applicationSwitcherContent

                Text(localization.text(settings.restrictTranscriptApps ? "statistics.transcripts.allowed_apps.note" : "echo.history.all"))
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var applicationSwitcherContent: some View {
        if isApplicationSwitcherExpanded {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: 142, maximum: 220),
                        spacing: 8,
                        alignment: .leading
                    )
                ],
                alignment: .leading,
                spacing: 8
            ) {
                allApplicationsButton(fillsAvailableWidth: true)
                ForEach(applications) { application in
                    applicationButton(application, fillsAvailableWidth: true)
                }
            }
        } else {
            HStack(spacing: 10) {
                allApplicationsButton(fillsAvailableWidth: false)

                Divider()
                    .frame(height: 42)

                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            ForEach(applications) { application in
                                applicationButton(
                                    application,
                                    fillsAvailableWidth: false
                                )
                                .id(application.id)
                            }
                        }
                    }
                    .compatibilityOnChange(of: activeApplicationKey) { applicationKey in
                        guard let applicationKey else { return }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            proxy.scrollTo(applicationKey, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private func allowedApplicationDisplayName(_ bundleIdentifier: String) -> String {
        let recordedName = model.transcriptRecords.first {
            $0.bundleIdentifier == bundleIdentifier
        }?.applicationName.nilIfBlank
            ?? model.recordingAssets.first {
                $0.bundleIdentifier == bundleIdentifier
            }?.applicationName?.nilIfBlank
        if let recordedName {
            return recordedName
        }
        if let applicationURL = TranscriptApplicationIconCache.applicationURL(
            for: bundleIdentifier
        ), let bundle = Bundle(url: applicationURL) {
            return (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?
                .nilIfBlank
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?
                .nilIfBlank
                ?? bundleIdentifier
        }
        return bundleIdentifier
    }

    private func presentAllowedApplicationsPicker() {
        let panel = NSOpenPanel()
        panel.title = localization.text("statistics.transcripts.allowed_apps.picker_title")
        panel.prompt = localization.text("statistics.transcripts.allowed_apps.picker_prompt")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.delegate = allowedAppsPickerDelegate
        panel.begin { response in
            guard response == .OK else { return }
            let identifiers = panel.urls.compactMap {
                Bundle(url: $0)?.bundleIdentifier
            }
            settings.addAllowedTranscriptApplications(identifiers)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "text.bubble")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text(localization.text(query.isEmpty ? "statistics.transcripts.empty" : "echo.history.none"))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 116)
    }

    private var historyContent: some View {
        let groups = dayGroups
        let items = TranscriptHistoryPresentationPolicy.timelineItems(
            for: groups,
            expandedDayKeys: expandedDayKeys
        )
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedApplication?.name
                        ?? localization.text("statistics.transcripts.all_records"))
                        .font(.system(size: 22, weight: .semibold))
                        .lineLimit(1)
                    Text(localizedEntryCount(
                        selectedApplication?.count ?? visibleTotalEntryCount
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 16)
            }

            applicationManagementPanel

            if let playbackFailure = model.recordingPlaybackError {
                GlassPanel {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(localization.text(playbackFailure.messageKey))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button {
                            model.clearRecordingPlaybackError()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.borderless)
                        .help(localization.text("common.action.close"))
                    }
                    .padding(10)
                }
            }

            if groups.isEmpty {
                GlassPanel {
                    Text("statistics.transcripts.no_recent_records")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        switch item {
                        case let .dayHeader(group):
                            dayHeaderView(group)
                                .padding(.top, index == 0 ? 0 : 12)
                        case let .entry(entry, isLast):
                            timelineEntryView(entry, isLast: isLast)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func allApplicationsButton(fillsAvailableWidth: Bool) -> some View {
        Button {
            selectedApplicationKey = nil
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(
                        selectedApplicationKey == nil ? Color.accentColor : Color.secondary
                    )
                    .frame(width: 32, height: 32)
                    .background(
                        Color.accentColor.opacity(selectedApplicationKey == nil ? 0.12 : 0.06),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("statistics.transcripts.all_applications")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        Text(localizedCount(visibleTotalEntryCount))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: fillsAvailableWidth ? nil : 166)
        .frame(maxWidth: fillsAvailableWidth ? .infinity : nil, alignment: .leading)
        .background(
            selectedApplicationKey == nil
                ? Color.accentColor.opacity(0.12)
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .foregroundStyle(selectedApplicationKey == nil ? Color.accentColor : Color.primary)
        .accessibilityAddTraits(selectedApplicationKey == nil ? .isSelected : [])
        .accessibilityValue(localizedEntryCount(visibleTotalEntryCount))
    }

    private func applicationButton(
        _ application: TranscriptApplicationSummary,
        fillsAvailableWidth: Bool
    ) -> some View {
        HStack(spacing: 0) {
            Button {
                selectedApplicationKey = application.id
            } label: {
                HStack(spacing: 9) {
                    applicationIcon(application, size: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(application.name)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                        Text(localizedCount(application.count))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.leading, 9)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(
                activeApplicationKey == application.id ? Color.accentColor : Color.primary
            )
            .accessibilityAddTraits(
                activeApplicationKey == application.id ? .isSelected : []
            )
            .accessibilityValue(localizedEntryCount(application.count))

            if settings.restrictTranscriptApps {
                Button {
                    confirmationRequest = .removeAllowedApplication(
                        applicationKey: application.id,
                        bundleIdentifier: application.bundleIdentifier,
                        name: application.name
                    )
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help(localization.text("statistics.transcripts.allowed_apps.remove"))
                .accessibilityLabel(Text(
                    "\(localization.text("statistics.transcripts.allowed_apps.remove")) " +
                        application.name
                ))
                .padding(.trailing, 8)
                .padding(.leading, 4)
            }
        }
        .frame(width: fillsAvailableWidth ? nil : 158)
        .frame(maxWidth: fillsAvailableWidth ? .infinity : nil, alignment: .leading)
        .background(
            activeApplicationKey == application.id
                ? Color.accentColor.opacity(0.12)
                : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func dayHeaderView(_ group: TranscriptDayGroup) -> some View {
        let isExpanded = expandedDayKeys.contains(group.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    toggleDay(group.id)
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 14)
                    Text(dayTitle(for: group.id, timeZoneIdentifier: group.entries.first?.timeZoneIdentifier))
                        .font(.system(size: 14, weight: .semibold))
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(localizedEntryCount(group.entries.count))
                        .font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 12)
                }
                .foregroundStyle(isExpanded ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 4)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(localizedEntryCount(group.entries.count))

            Divider()
        }
    }

    @ViewBuilder
    private func timelineEntryView(
        _ entry: TranscriptHistoryEntry,
        isLast: Bool
    ) -> some View {
        switch entry {
        case let .transcript(record):
            timelineRecordRow(record, isLast: isLast)
        case let .recording(asset):
            recordingRow(asset, isLast: isLast)
        }
    }

    private func recordingRow(_ asset: RecordingAssetManifest, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(Color.orange.opacity(0.78))
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                Circle()
                    .fill(Color.orange)
                    .frame(width: 8, height: 8)
                    .padding(.top, 17)
            }
            .frame(width: 28)
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Text(timeText(asset.endedAt, timeZoneIdentifier: asset.timeZoneIdentifier))
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(width: 64, alignment: .leading)
                    HStack(spacing: 8) {
                        applicationIcon(bundleIdentifier: asset.bundleIdentifier ?? "", size: 24)
                        Text(applicationDisplayName(
                            name: asset.applicationName.flatMap { $0.nilIfBlank },
                            bundleIdentifier: asset.bundleIdentifier
                        ))
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                    }
                    .frame(width: 126, alignment: .leading)
                    Label(
                        String(format: localization.text("statistics.transcripts.recording_duration"),
                               Int(asset.duration.rounded())),
                        systemImage: "waveform"
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    HStack(spacing: 10) {
                        recordingPlaybackButton(asset)
                        recordingStopButton(asset)
                        Button { model.exportRecording(asset) } label: {
                            Image(systemName: "square.and.arrow.up")
                                .frame(width: 20, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .help(localization.text("statistics.transcripts.recording_export"))
                        Button(role: .destructive) {
                            confirmationRequest = .recording(asset)
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 20, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .help(localization.text("statistics.transcripts.recording_delete"))
                    }
                    .fixedSize()
                }
                .padding(.vertical, 9)
                if !isLast { Divider() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func timelineRecordRow(_ record: TranscriptRecord, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .top) {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.78))
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, 17)
            }
            .frame(width: 28)

            VStack(spacing: 0) {
                transcriptRow(record)
                if !isLast {
                    Divider()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func applicationDisplayName(name: String?, bundleIdentifier: String?) -> String {
        if let name = name?.nilIfBlank {
            return name
        }
        if let bundleIdentifier = bundleIdentifier?.nilIfBlank,
           let applicationURL = TranscriptApplicationIconCache.applicationURL(
               for: bundleIdentifier
           ),
           let bundle = Bundle(url: applicationURL),
           let displayName = (
               bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
           )?.nilIfBlank
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)?.nilIfBlank {
            return displayName
        }
        return localization.text("statistics.transcripts.unknown_application")
    }

    private func applicationIcon(
        _ application: TranscriptApplicationSummary,
        size: CGFloat
    ) -> some View {
        applicationIcon(bundleIdentifier: application.bundleIdentifier, size: size)
    }

    private func applicationIcon(
        bundleIdentifier: String,
        size: CGFloat
    ) -> some View {
        Group {
            if let image = TranscriptApplicationIconCache.icon(for: bundleIdentifier) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.secondary)
                    .padding(size * 0.18)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var deleteAllRow: some View {
        HStack(alignment: .center, spacing: 16) {
            Text("statistics.transcripts.description")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 18)

            Button("statistics.transcripts.delete_all", role: .destructive) {
                confirmationRequest = .all
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
        }
        .padding(.vertical, 4)
    }

    private func transcriptRow(_ record: TranscriptRecord) -> some View {
        let linkedAsset = recordingAssetsBySessionID[record.sessionID]
        return HStack(alignment: .top, spacing: 12) {
            Text(timeText(record))
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 64, alignment: .leading)

            HStack(spacing: 8) {
                applicationIcon(bundleIdentifier: record.bundleIdentifier, size: 24)
                Text(applicationDisplayName(
                    name: record.applicationName.nilIfBlank,
                    bundleIdentifier: record.bundleIdentifier
                ))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .frame(width: 126, alignment: .leading)

            Text(record.originalTranscript)
                .font(.system(size: 13))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Button {
                    settings.markEcho([record.id], favorite: !settings.echoMarks[record.id, default: EchoMark()].favorite)
                } label: {
                    Image(systemName: settings.echoMarks[record.id]?.favorite == true ? "star.fill" : "star")
                        .foregroundStyle(settings.echoMarks[record.id]?.favorite == true ? Color.orange : Color.secondary)
                }.buttonStyle(.plain).help("echo.library.favorite_toggle")
                Button {
                    guard model.copyTranscript(record) else { return }
                    copiedRecordID = record.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if copiedRecordID == record.id {
                            copiedRecordID = nil
                        }
                    }
                } label: {
                    Image(systemName: copiedRecordID == record.id ? "checkmark" : "doc.on.doc")
                        .frame(width: 20, height: 24)
                }
                .buttonStyle(.borderless)
                .help(localization.text("statistics.transcripts.copy"))

                if let asset = linkedAsset {
                    recordingPlaybackButton(asset)
                    recordingStopButton(asset)

                    Button { model.exportRecording(asset) } label: {
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: 20, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .help(localization.text("statistics.transcripts.recording_export"))
                }

                Button(role: .destructive) {
                    if let linkedAsset {
                        confirmationRequest = .entry(record, recording: linkedAsset)
                    } else {
                        confirmationRequest = .record(record)
                    }
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 20, height: 24)
                }
                .buttonStyle(.borderless)
                .help(localization.text(
                    linkedAsset == nil
                        ? "statistics.transcripts.delete_record"
                        : "statistics.transcripts.delete_entry"
                ))
            }
            .fixedSize()
        }
        .padding(.vertical, 9)
    }

    private func recordingPlaybackButton(_ asset: RecordingAssetManifest) -> some View {
        Button {
            model.playRecording(asset)
        } label: {
            Image(systemName: model.recordingPlaybackAssetID == asset.id &&
                model.isRecordingPlaybackPlaying ? "pause.fill" : "play.fill")
                .frame(width: 20, height: 24)
        }
        .buttonStyle(.borderless)
        .help(localization.text(
            model.recordingPlaybackAssetID == asset.id
                ? (model.isRecordingPlaybackPlaying
                    ? "statistics.transcripts.recording_pause"
                    : "statistics.transcripts.recording_resume")
                : "statistics.transcripts.recording_play"
        ))
    }

    private func recordingStopButton(_ asset: RecordingAssetManifest) -> some View {
        Button {
            model.stopRecordingPlayback()
        } label: {
            Image(systemName: "stop.fill")
                .frame(width: 20, height: 24)
        }
        .buttonStyle(.borderless)
        .disabled(model.recordingPlaybackAssetID != asset.id)
        .help(localization.text("statistics.transcripts.recording_stop"))
        .accessibilityLabel(localization.text("statistics.transcripts.recording_stop"))
    }

    private func normalizeSelection() {
        guard let current = selectedApplicationKey else { return }
        guard applications.contains(where: { $0.id == current }) else {
            selectedApplicationKey = nil
            return
        }
    }

    private func logDisplayDiagnostics() {
        let loadedCount = model.transcriptRecords.count
        guard loadedCount > 0 else {
            lastDisplayDiagnosticSignature = nil
            return
        }

        let eligibleCount = dayGroups.reduce(0) { $0 + transcriptCount(in: $1) }
        let displayedCount = dayGroups.reduce(0) { count, group in
            count + (expandedDayKeys.contains(group.id) ? transcriptCount(in: group) : 0)
        }
        guard displayedCount == 0 else {
            lastDisplayDiagnosticSignature = nil
            return
        }

        let reason: String
        if eligibleCount > 0 {
            reason = "date_groups_collapsed"
        } else if let activeApplicationKey {
            reason = model.transcriptRecords.contains {
                $0.applicationKey == activeApplicationKey
            } ? "grouping_empty" : "application_filter_no_match"
        } else if model.transcriptRecords.allSatisfy({
            $0.endedAt < presentationNow.addingTimeInterval(
                -TranscriptHistoryPresentationPolicy.recentWindow
            )
        }) {
            reason = "outside_recent_window"
        } else {
            reason = "no_visible_records"
        }

        let applicationKey = activeApplicationKey ?? "all"
        let signature = "\(reason)|\(applicationKey)|\(loadedCount)|" +
            "\(eligibleCount)|\(displayedCount)"
        guard lastDisplayDiagnosticSignature != signature else { return }
        lastDisplayDiagnosticSignature = signature
        AppLogger.shared.write(
            "TRANSCRIPT HISTORY display_failed " +
                "reason=\(reason) application_key=\(applicationKey) " +
                "loaded_count=\(loadedCount) eligible_count=\(eligibleCount) " +
                "displayed_count=\(displayedCount)"
        )
    }

    private func normalizeExpandedDays() {
        let validKeys = Set(dayGroups.map(\.id))
        expandedDayKeys.formIntersection(validKeys)
        if expandedDayKeys.isEmpty {
            expandedDayKeys.formUnion(newestExpandableDayKeys)
        }
    }

    private func resetExpandedDays() {
        expandedDayKeys = newestExpandableDayKeys
    }

    private var newestExpandableDayKeys: Set<String> {
        Set(dayGroups.prefix(1).map(\.id))
    }

    private func transcriptCount(in group: TranscriptDayGroup) -> Int {
        group.entries.reduce(0) { count, entry in
            if case .transcript = entry { return count + 1 }
            return count
        }
    }

    private func toggleDay(_ dayKey: String) {
        if expandedDayKeys.contains(dayKey) {
            expandedDayKeys.remove(dayKey)
        } else {
            expandedDayKeys.insert(dayKey)
        }
    }

    private func confirmationAlert(_ request: TranscriptHistoryConfirmation) -> Alert {
        switch request {
        case let .removeAllowedApplication(_, bundleIdentifier, name):
            let title = String(
                format: localization.text(
                    "statistics.transcripts.allowed_apps.remove_confirm.title"
                ),
                locale: localization.locale,
                name
            )
            return Alert(
                title: Text(title),
                message: Text(localization.text(
                    "statistics.transcripts.allowed_apps.remove_confirm.message"
                )),
                primaryButton: .destructive(Text(localization.text(
                    "statistics.transcripts.allowed_apps.remove"
                ))) {
                    settings.removeAllowedTranscriptApplication(bundleIdentifier)
                    model.deleteTranscriptApplication(bundleIdentifier: bundleIdentifier)
                    model.deleteRecordingApplication(bundleIdentifier: bundleIdentifier)
                },
                secondaryButton: .cancel(Text(localization.text("common.action.cancel")))
            )
        case .addAllowedApplication:
            return Alert(
                title: Text(localization.text(
                    "statistics.transcripts.allowed_apps.add_confirm.title"
                )),
                message: Text(localization.text(
                    "statistics.transcripts.allowed_apps.add_confirm.message"
                )),
                primaryButton: .default(Text(localization.text(
                    "statistics.transcripts.allowed_apps.add_confirm.confirm"
                ))) {
                    DispatchQueue.main.async {
                        presentAllowedApplicationsPicker()
                    }
                },
                secondaryButton: .cancel(Text(localization.text("common.action.cancel")))
            )
        case .record:
            return deletionAlert(
                titleKey: "statistics.transcripts.delete_record_confirm.title",
                message: localization.text("statistics.transcripts.delete_record_confirm.message"),
                request: request
            )
        case .entry:
            return deletionAlert(
                titleKey: "statistics.transcripts.delete_entry_confirm.title",
                message: localization.text("statistics.transcripts.delete_entry_confirm.message"),
                request: request
            )
        case .recording:
            return deletionAlert(
                titleKey: "statistics.transcripts.recording_delete_confirm.title",
                message: localization.text("statistics.transcripts.recording_delete_confirm.message"),
                request: request
            )
        case .all:
            return deletionAlert(
                titleKey: "statistics.transcripts.delete_all_confirm.title",
                message: localization.text("statistics.transcripts.delete_all_confirm.message"),
                request: request
            )
        }
    }

    private func deletionAlert(
        titleKey: String,
        message: String,
        request: TranscriptHistoryConfirmation
    ) -> Alert {
        Alert(
            title: Text(localization.text(titleKey)),
            message: Text(message),
            primaryButton: .destructive(Text(localization.text("common.action.delete"))) {
                performDeletion(request)
            },
            secondaryButton: .cancel(Text(localization.text("common.action.cancel")))
        )
    }

    private func performDeletion(_ request: TranscriptHistoryConfirmation) {
        switch request {
        case let .record(record):
            model.deleteTranscriptRecord(record)
        case let .entry(record, recording):
            model.deleteTranscriptRecordAndRecording(record, recording: recording)
        case let .recording(asset):
            model.deleteRecording(asset)
        case .removeAllowedApplication, .addAllowedApplication:
            break
        case .all:
            model.deleteAllTranscripts()
            model.deleteAllRecordings()
        }
    }

    private func dayTitle(for dayKey: String, timeZoneIdentifier: String?) -> String {
        guard let timeZoneIdentifier,
              let timeZone = TimeZone(identifier: timeZoneIdentifier)
        else { return dayKey }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = timeZone
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: dayKey) else { return dayKey }
        let formatter = DateFormatter()
        formatter.locale = localization.locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func timeText(_ record: TranscriptRecord) -> String {
        TranscriptHistoryFormatting.timeText(
            record.endedAt,
            timeZoneIdentifier: record.timeZoneIdentifier,
            locale: localization.locale
        )
    }

    private func timeText(_ date: Date, timeZoneIdentifier: String) -> String {
        TranscriptHistoryFormatting.timeText(
            date,
            timeZoneIdentifier: timeZoneIdentifier,
            locale: localization.locale
        )
    }

    private func localizedCount(_ count: Int) -> String {
        TranscriptHistoryFormatting.count(count, locale: localization.locale)
    }

    private func localizedEntryCount(_ count: Int) -> String {
        String(
            format: localization.text(count == 1
                ? "statistics.transcripts.entry_count_one"
                : "statistics.transcripts.entry_count"),
            locale: localization.locale,
            localizedCount(count)
        )
    }
}

private final class TranscriptAllowedAppsPickerDelegate: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        guard let bundleIdentifier = Bundle(url: url)?.bundleIdentifier else {
            return true
        }
        return !TranscriptAccessPolicy.isExcluded(bundleIdentifier: bundleIdentifier)
    }
}

private enum TranscriptApplicationIconCache {
    private static let applicationURLs = NSCache<NSString, NSURL>()
    private static let images = NSCache<NSString, NSImage>()

    static func applicationURL(for bundleIdentifier: String) -> URL? {
        guard !bundleIdentifier.isEmpty else { return nil }
        let key = bundleIdentifier as NSString
        if let cached = applicationURLs.object(forKey: key) {
            return cached as URL
        }
        guard let url = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleIdentifier
        ) else { return nil }
        applicationURLs.setObject(url as NSURL, forKey: key)
        return url
    }

    static func icon(for bundleIdentifier: String) -> NSImage? {
        guard !bundleIdentifier.isEmpty else { return nil }
        let key = bundleIdentifier as NSString
        if let cached = images.object(forKey: key) {
            return cached
        }
        guard let applicationURL = applicationURL(for: bundleIdentifier) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: applicationURL.path)
        images.setObject(image, forKey: key)
        return image
    }
}

private enum TranscriptHistoryFormatting {
    private static let timeFormatters = NSCache<NSString, DateFormatter>()
    private static let countFormatters = NSCache<NSString, NumberFormatter>()

    static func timeText(
        _ date: Date,
        timeZoneIdentifier: String,
        locale: Locale
    ) -> String {
        let key = "\(locale.identifier)|\(timeZoneIdentifier)" as NSString
        let formatter: DateFormatter
        if let cached = timeFormatters.object(forKey: key) {
            formatter = cached
        } else {
            let created = DateFormatter()
            created.locale = locale
            created.timeZone = TimeZone(identifier: timeZoneIdentifier)
            created.dateStyle = .none
            created.timeStyle = .short
            timeFormatters.setObject(created, forKey: key)
            formatter = created
        }
        return formatter.string(from: date)
    }

    static func count(_ count: Int, locale: Locale) -> String {
        let key = locale.identifier as NSString
        let formatter: NumberFormatter
        if let cached = countFormatters.object(forKey: key) {
            formatter = cached
        } else {
            let created = NumberFormatter()
            created.locale = locale
            created.numberStyle = .decimal
            countFormatters.setObject(created, forKey: key)
            formatter = created
        }
        return formatter.string(from: NSNumber(value: count)) ?? String(count)
    }
}

private extension String {
    var nilIfBlank: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}


struct EchoMark: Codable, Equatable {
    var favorite = false
    var category = ""
    var tag = ""
}

private struct EchoLibraryView: View {
    @EnvironmentObject private var localization: LocalizationStore
    @ObservedObject var model: BridgeAppModel
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var favorites = false
    @State private var category = ""
    @State private var query = ""
    @State private var selected = Set<UUID>()
    @State private var draft = ""
    @State private var editingTag = false
    @State private var editing = false

    private var allowed: [TranscriptRecord] {
        let policy = settings.transcriptAccessPolicy
        return model.transcriptRecords.filter { policy.isAllowed(bundleIdentifier:$0.bundleIdentifier) }
    }
    private var rows: [TranscriptRecord] {
        let marks = settings.echoMarks
        return allowed.filter { row in
            let mark = marks[row.id] ?? EchoMark()
            return (!favorites || mark.favorite) && (category.isEmpty || mark.category == category) &&
                (query.isEmpty || [row.applicationName,row.originalTranscript,mark.category,mark.tag]
                    .contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    private func change(_ ids: Set<UUID>, favorite: Bool? = nil, category: String? = nil, tag: String? = nil) {
        settings.markEcho(ids.intersection(Set(rows.map(\.id))),favorite:favorite,category:category,tag:tag)
        selected = []
    }

    var body: some View {
        let records = rows
        let ids = Set(records.map(\.id))
        let visible = selected.intersection(ids)
        let categories = Set(allowed.compactMap { settings.echoMarks[$0.id]?.category }).filter { !$0.isEmpty }
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("echo.library.title").font(.title2.bold())
                Text(String(format: localization.text("echo.library.count"), records.count)).foregroundStyle(.secondary)
                Spacer()
                Button("echo.done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("",selection:$favorites) {
                    Text("echo.library.all").tag(false)
                    Text("echo.library.favorites").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:130)
                Picker("echo.library.category",selection:$category) {
                    Text("echo.library.every").tag("")
                    ForEach(categories.union(category.isEmpty ? [] : [category]).sorted(),id:\.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width:155)
                TextField("echo.library.search",text:$query).textFieldStyle(.roundedBorder)
            }
            List(records,selection:$selected) { record in
                let mark = settings.echoMarks[record.id] ?? EchoMark()
                HStack(alignment:.top, spacing:10) {
                    Button { settings.markEcho([record.id],favorite: !mark.favorite) } label: {
                        Image(systemName:mark.favorite ? "star.fill" : "star")
                            .foregroundStyle(mark.favorite ? Color.orange : Color.secondary)
                    }.buttonStyle(.borderless).help("echo.library.favorite_toggle")
                    VStack(alignment:.leading,spacing:5) {
                        HStack {
                            Text(record.applicationName).fontWeight(.medium)
                            if !mark.category.isEmpty { Text(mark.category).foregroundStyle(Color.accentColor) }
                            if !mark.tag.isEmpty { Text("#" + mark.tag) }
                            Spacer()
                            Text(record.endedAt.formatted(date:.abbreviated,time:.shortened))
                        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(record.originalTranscript).fixedSize(horizontal:false,vertical:true)
                    }
                    Button { _ = model.copyTranscript(record) } label: { Image(systemName:"doc.on.doc") }
                        .buttonStyle(.borderless).help("common.action.copy")
                }.padding(.vertical,5).tag(record.id)
            }.overlay { if records.isEmpty { Text("echo.library.empty").foregroundStyle(.secondary) } }
            HStack {
                Button(localization.text(visible == ids ? "echo.library.clear_selection" : "echo.library.select_all")) { selected = visible == ids ? [] : ids }.disabled(ids.isEmpty)
                Text(String(format: localization.text("echo.library.selected"), visible.count)).foregroundStyle(.secondary)
                Spacer()
                Group {
                    Button("echo.library.favorite") { change(visible,favorite:true) }
                    Button("echo.library.unfavorite") { change(visible,favorite:false) }
                    Button("echo.library.set_category") { edit(visible,tag:false) }
                    Button("echo.library.set_tag") { edit(visible,tag:true) }
                }.disabled(visible.isEmpty)
            }
            Text("echo.library.hint")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20).frame(width:750,height:540)
        .compatibilityOnChange(of:ids) { _ in selected.formIntersection(ids) }
        .alert(localization.text(editingTag ? "echo.library.edit_tag" : "echo.library.edit_category"),isPresented:$editing) {
            TextField("echo.library.clear",text:$draft)
            Button("common.action.cancel",role:.cancel) {}
            Button("echo.library.apply") {
                change(visible,category:editingTag ? nil : draft,tag:editingTag ? draft : nil)
            }
        }
    }

    private func edit(_ ids: Set<UUID>,tag: Bool) {
        editingTag = tag
        let mark = ids.count == 1 ? ids.first.flatMap { settings.echoMarks[$0] } : nil
        draft = (tag ? mark?.tag : mark?.category) ?? ""
        editing = true
    }
}
