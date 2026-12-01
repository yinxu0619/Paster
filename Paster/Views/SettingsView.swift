import SwiftUI
import SwiftData

/// 设置界面（第 4 轮新增）。
///
/// 分为通用、历史、隐私三个分组：开机自启、历史上限、一键清空、排除应用列表。
struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @StateObject private var viewModel = SettingsViewModel()

    @State private var showingClearConfirm = false
    /// 热键注册失败时的提示（通常是组合键已被其它应用占用）；成功或重新打开录制时清空。
    @State private var hotKeyError: String?
    /// 正在拖动「横向条高度」滑杆：期间每次数值变化都更新屏幕上的预览。
    @State private var isDraggingBarHeight = false

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label(L10n.tr("tab.general"), systemImage: "gearshape") }
            privacyTab
                .tabItem { Label(L10n.tr("tab.privacy"), systemImage: "hand.raised") }
            AboutView()
                .tabItem { Label(L10n.tr("tab.about"), systemImage: "info.circle") }
        }
        .frame(width: 460, height: 420)
        .id(settings.appLanguage)
    }

    // MARK: - 通用

    private var generalTab: some View {
        Form {
            Section(L10n.tr("settings.language")) {
                Picker(L10n.tr("settings.languagePicker"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
            }

            Section(L10n.tr("settings.startup")) {
                Toggle(L10n.tr("settings.launchAtLogin"), isOn: $settings.launchAtLogin)
            }

            Section(L10n.tr("settings.shortcuts")) {
                HStack {
                    Text(L10n.tr("settings.showPanel"))
                    Spacer()
                    HotKeyRecorder(keyCode: $settings.hotKeyCode, modifiers: $settings.hotKeyModifiers,
                                   languageToken: settings.appLanguage.rawValue) { code, mods in
                        let ok = settings.updateHotKey(keyCode: code, modifiers: mods)
                        hotKeyError = ok ? nil : L10n.tr("settings.hotkeyConflict")
                        return ok
                    }
                    .frame(width: 150, height: 24)
                    Button(L10n.tr("settings.resetDefault")) {
                        let ok = settings.resetHotKeyToDefault()
                        hotKeyError = ok ? nil : L10n.tr("settings.hotkeyConflict")
                    }
                }
                if let hotKeyError {
                    Text(hotKeyError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Text(L10n.tr("settings.hotkeyHint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker(L10n.tr("settings.plainPaste"), selection: $settings.plainPasteShortcut) {
                    ForEach(PlainPasteShortcut.allCases) { shortcut in
                        Text(shortcut.displayName).tag(shortcut)
                    }
                }
                Text(L10n.tr("settings.plainPasteHint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.tr("settings.panelPosition")) {
                Picker(L10n.tr("settings.panelPositionPicker"), selection: $settings.panelPosition) {
                    ForEach(PanelPosition.allCases) { position in
                        Text(position.displayName).tag(position)
                    }
                }
                Text(L10n.tr("settings.panelPositionHint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if settings.panelPosition == .bottom || settings.panelPosition == .top {
                    Toggle(L10n.tr("settings.barAttachEdge"), isOn: $settings.barAttachToScreenEdge)
                    Text(L10n.tr("settings.barAttachEdgeHint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L10n.tr("settings.barHeight"))
                            Spacer()
                            Text(L10n.tr("settings.barHeightUnit", Int(settings.barHeight)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $settings.barHeight,
                               in: AppSettings.barHeightRange,
                               step: 10) {
                            Text(L10n.tr("settings.barHeight"))
                        } minimumValueLabel: {
                            Image(systemName: "rectangle.compress.vertical")
                        } maximumValueLabel: {
                            Image(systemName: "rectangle.expand.vertical")
                        } onEditingChanged: { editing in
                            // 拖动期间在屏幕上按真实位置画出横向条，松手后淡出。
                            isDraggingBarHeight = editing
                            if editing {
                                BarHeightPreview.shared.show(height: settings.barHeight)
                            } else {
                                BarHeightPreview.shared.hide()
                            }
                        }
                        .onChange(of: settings.barHeight) { _, height in
                            if isDraggingBarHeight { BarHeightPreview.shared.show(height: height) }
                        }
                        barHeightPreview
                        Text(L10n.tr("settings.barHeightHint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section(L10n.tr("settings.animations")) {
                Picker(L10n.tr("effects.preset"), selection: $settings.effectsPreset) {
                    ForEach(EffectsPreset.selectable) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                    if settings.effectsPreset == .custom {
                        Text(EffectsPreset.custom.displayName).tag(EffectsPreset.custom)
                    }
                }
                .pickerStyle(.segmented)
                Text(L10n.tr("effects.preset.\(settings.effectsPreset.rawValue).hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker(L10n.tr("settings.panelAnimation"), selection: $settings.panelAnimation) {
                    ForEach(PanelAnimation.allCases) { animation in
                        Text(animation.displayName).tag(animation)
                    }
                }
                Toggle(L10n.tr("settings.listAnimations"), isOn: $settings.listAnimations)
                Toggle(L10n.tr("effects.keyRepeatAnimation"), isOn: $settings.keyRepeatAnimation)
                    .disabled(!settings.listAnimations)
                Toggle(L10n.tr("effects.hoverAnimation"), isOn: $settings.hoverAnimation)
                Toggle(L10n.tr("effects.selectionShadow"), isOn: $settings.selectionShadow)
                Text(L10n.tr("settings.animationsHint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(L10n.tr("settings.history")) {
                Stepper(value: $settings.historyLimit, in: 20...2000, step: 20) {
                    HStack {
                        Text(L10n.tr("settings.historyLimit"))
                        Spacer()
                        Text(L10n.tr("settings.historyLimitCount", settings.historyLimit))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(L10n.tr("settings.historyLimitHint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HistoryAgeCleanupView(onDelete: viewModel.refreshStorageStats)

                Button(role: .destructive) {
                    showingClearConfirm = true
                } label: {
                    Label(L10n.tr("settings.clearAllHistory"), systemImage: "trash")
                }
                .confirmationDialog(L10n.tr("settings.clearConfirm"),
                                    isPresented: $showingClearConfirm,
                                    titleVisibility: .visible) {
                    Button(L10n.tr("settings.clear"), role: .destructive) {
                        viewModel.clearAllHistory()
                    }
                    Button(L10n.tr("settings.cancel"), role: .cancel) {}
                }
            }

            storageSection
        }
        .formStyle(.grouped)
        .onAppear { viewModel.refreshStorageStats() }
    }

    // MARK: - 存储

    /// 数据文件占用、可回收空间、解码缓存，以及整理 / 清缓存 / 定位文件三个动作。
    @ViewBuilder
    private var storageSection: some View {
        Section(L10n.tr("settings.storage")) {
            if let stats = viewModel.storageStats {
                LabeledContent(L10n.tr("settings.storageFile")) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(SettingsViewModel.format(bytes: stats.fileBytes))
                        Text(L10n.tr("settings.storageReclaimable", SettingsViewModel.format(bytes: stats.reclaimableBytes)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent(L10n.tr("settings.storageItems", stats.itemCount, stats.imageCount)) {
                    Text(L10n.tr("settings.storageImageBytes",
                                 SettingsViewModel.format(bytes: stats.imageBytes),
                                 SettingsViewModel.format(bytes: stats.thumbnailBytes)))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(L10n.tr("settings.storageUnavailable"))
                    .foregroundStyle(.secondary)
            }
            LabeledContent(L10n.tr("settings.storageCache")) {
                Text(L10n.tr("settings.storageCacheCount", viewModel.thumbnailCacheCount))
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button {
                    viewModel.compactStorage()
                } label: {
                    Label(L10n.tr("settings.compactStorage"), systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .disabled(viewModel.storageStats == nil)
                Button {
                    viewModel.clearThumbnailCache()
                } label: {
                    Label(L10n.tr("settings.clearThumbnailCache"), systemImage: "photo.on.rectangle")
                }
                .disabled(viewModel.thumbnailCacheCount == 0)
                Spacer()
                Button(L10n.tr("settings.showStorageFolder")) {
                    viewModel.revealStorageInFinder()
                }
                .disabled(viewModel.storageStats == nil)
            }
            if let message = viewModel.compactMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(L10n.tr("settings.compactHint"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 高度可视化预览：示意屏幕中横向条所占高度比例。
    private var barHeightPreview: some View {
        let isTop = settings.panelPosition == .top
        // 以屏幕可见高度约 900pt 作为示意基准换算占比。
        let ratio = min(0.6, max(0.1, settings.barHeight / 900))
        return GeometryReader { geo in
            let h = geo.size.height
            let barH = max(8, h * ratio)
            ZStack(alignment: isTop ? .top : .bottom) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.12))
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.accentColor.opacity(0.75))
                    .frame(height: barH)
                    .padding(3)
                    .overlay(alignment: isTop ? .top : .bottom) {
                        Text("Paster")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(barH > 22 ? 4 : 0)
                            .opacity(barH > 22 ? 1 : 0)
                    }
            }
        }
        .frame(height: 64)
        .animation(.easeInOut(duration: 0.15), value: settings.barHeight)
    }

    // MARK: - 隐私

    private var privacyTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.tr("settings.excludedApps"))
                .font(.headline)
            Text(L10n.tr("settings.excludedAppsHint"))
                .font(.caption)
                .foregroundStyle(.secondary)

            excludedList

            HStack {
                addAppMenu
                Spacer()
                Button {
                    viewModel.refreshRunningApps()
                } label: {
                    Label(L10n.tr("settings.refreshApps"), systemImage: "arrow.clockwise")
                }
            }
        }
        .padding(16)
    }

    private var excludedList: some View {
        Group {
            if settings.excludedBundleIDs.isEmpty {
                Text(L10n.tr("settings.noExcludedApps"))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                        HStack {
                            Image(nsImage: AppIconProvider.shared.icon(forBundleID: bundleID))
                                .resizable()
                                .frame(width: 18, height: 18)
                            Text(viewModel.displayName(forBundleID: bundleID))
                            Spacer()
                            Button {
                                settings.removeExcluded(bundleID: bundleID)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.secondary.opacity(0.2))
        )
    }

    private var addAppMenu: some View {
        Menu {
            ForEach(viewModel.runningApps) { app in
                if !settings.excludedBundleIDs.contains(app.bundleID) {
                    Button {
                        settings.addExcluded(bundleID: app.bundleID)
                    } label: {
                        Text(app.name)
                    }
                }
            }
        } label: {
            Label(L10n.tr("settings.addApp"), systemImage: "plus")
        }
    }
}

private struct HistoryAgeCleanupView: View {
    let onDelete: () -> Void
    @State private var days = 30.0
    @State private var cutoff = Date.now
    @State private var count: Int?
    @State private var confirming = false
    @State private var deleteFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Slider(value: $days, in: 1...365, step: 1) {
                Text(L10n.tr("settings.ageThreshold", Int(days)))
            }
            HStack {
                Text(count.map { L10n.tr("settings.ageCount", $0) } ?? L10n.tr("settings.ageCountError"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("settings.ageDelete"), role: .destructive) { confirming = true }
                    .disabled((count ?? 0) == 0)
                    .confirmationDialog(L10n.tr("settings.ageConfirm", Int(days), count ?? 0),
                                        isPresented: $confirming, titleVisibility: .visible) {
                        Button(L10n.tr("settings.ageDelete"), role: .destructive) {
                            do {
                                try PersistenceManager.shared.deleteUnpinnedItems(before: cutoff)
                                deleteFailed = false
                                onDelete()
                            } catch { deleteFailed = true }
                            refreshCount()
                        }
                        Button(L10n.tr("settings.cancel"), role: .cancel) {}
                    }
            }
            if deleteFailed { Text(L10n.tr("settings.ageDeleteError")).foregroundStyle(.red) }
        }
        .onAppear { updateCutoff() }
        .onChange(of: days) { _, _ in updateCutoff() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave,
                                                         object: PersistenceManager.shared.mainContext)) { _ in refreshCount() }
    }

    private func updateCutoff() {
        cutoff = Date.now.addingTimeInterval(-days * 86_400)
        deleteFailed = false
        refreshCount()
    }

    private func refreshCount() {
        count = try? PersistenceManager.shared.countUnpinnedItems(before: cutoff)
    }
}
