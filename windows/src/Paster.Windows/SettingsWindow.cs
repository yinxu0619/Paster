using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Paster.Windows.Models;
using Paster.Windows.Native;
using Paster.Windows.Services;
using Paster.Windows.Utilities;
using Paster.Windows.ViewModels;
using System.Diagnostics;
using System.Globalization;
using Windows.Graphics;
using Windows.System;
using WinRT.Interop;

namespace Paster.Windows;

public sealed class SettingsWindow : Window
{
    /// <summary>
    /// Floor on a code's column so the modules stay resolvable by a phone camera however narrow
    /// the window gets, and a ceiling on its height so two portrait cards side by side still fit
    /// on the page without scrolling.
    /// </summary>
    private const double DonateCodeMinWidth = 150;
    private const double DonateCodeMaxHeight = 300;

    private readonly AppSettings _settings;
    private readonly ClipboardViewModel _viewModel;
    private readonly Action _onSettingsChanged;
    private readonly ComboBox _languageBox = new();
    private readonly ComboBox _positionBox = new();
    private readonly Slider _heightSlider = new();
    private readonly Slider _animationSlider = new();
    private readonly Slider _opacitySlider = new();
    private readonly ToggleSwitch _acrylicToggle = new();
    private readonly NumberBox _historyLimitBox = new();
    private readonly ToggleSwitch _launchAtLoginToggle = new();
    private readonly TextBlock _statusText = new();
    private readonly HotKeyService? _hotKeys;
    private readonly Button _hotKeyButton = new();
    private readonly Button _clearHistoryButton = new();
    private readonly Slider _ageDays = new() { Minimum = 1, Maximum = 365, StepFrequency = 1, Value = 30 };
    private readonly TextBlock _ageCount = new();
    private readonly Button _deleteOlder = new() { IsEnabled = false };
    private (DateTimeOffset Cutoff, int Days, int Count)? _agePreview;
    private int _ageRevision;
    private readonly TextBlock _storageFileText = new();
    private readonly TextBlock _storageItemsText = new();
    private readonly TextBlock _storageCacheText = new();
    private readonly Button _compactButton = new();
    private readonly Button _clearCacheButton = new();
    private readonly Func<int>? _previewCacheCount;
    private readonly Action? _clearPreviewCache;
    private bool _compacting;
    private bool _confirmingClear;
    private bool _recordingHotKey;
    private bool _suppressLaunchAtLoginToggle;
    private bool IsChinese => _settings.Language == AppLanguage.ChineseSimplified ||
                              (_settings.Language == AppLanguage.System &&
                               CultureInfo.CurrentUICulture.TwoLetterISOLanguageName.Equals("zh", StringComparison.OrdinalIgnoreCase));

    public SettingsWindow(AppSettings settings, ClipboardViewModel viewModel, Action onSettingsChanged, HotKeyService? hotKeys,
        Func<int>? previewCacheCount = null, Action? clearPreviewCache = null)
    {
        _settings = settings;
        _viewModel = viewModel;
        _onSettingsChanged = onSettingsChanged;
        _hotKeys = hotKeys;
        _previewCacheCount = previewCacheCount;
        _clearPreviewCache = clearPreviewCache;
        Title = T("Paster Settings", "Paster 设置");
        Content = BuildContent();
        ConfigureWindow();
        // The window is kept alive between openings; refresh the numbers whenever it comes back.
        Activated += (_, e) =>
        {
            if (e.WindowActivationState != WindowActivationState.Deactivated)
            {
                _ = RefreshStorageStatsAsync();
                _ = RefreshAgePreviewAsync();
            }
        };
    }

    private UIElement BuildContent()
    {
        var root = new ScrollViewer
        {
            Content = new StackPanel
            {
                Spacing = 16,
                Padding = new Thickness(20),
                Background = ThemeBrushes.SettingsBackground
            }
        };
        var panel = (StackPanel)root.Content;
        root.ActualThemeChanged += (_, _) => ThemeBrushes.Apply(root.ActualTheme == ElementTheme.Dark);

        panel.Children.Add(new TextBlock
        {
            Text = "Paster",
            FontSize = 26,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = ThemeBrushes.PrimaryText
        });

        _launchAtLoginToggle.OnContent = T("On", "开");
        _launchAtLoginToggle.OffContent = T("Off", "关");
        _launchAtLoginToggle.IsOn = StartupService.IsEnabled() ?? _settings.LaunchAtLogin;
        _launchAtLoginToggle.Toggled += LaunchAtLogin_Toggled;

        panel.Children.Add(Section(T("General", "常规"), new UIElement[]
        {
            LabeledControl(T("Launch at login", "开机启动"), _launchAtLoginToggle)
        }));

        BuildHotKeyRecorder();

        panel.Children.Add(Section(T("Shortcuts", "快捷键"), new UIElement[]
        {
            LabeledControl(T("Show / hide panel", "显示/隐藏面板"), _hotKeyButton),
            LabelValue(T("Paste as plain text", "纯文本粘贴"), "Ctrl+Shift+Enter"),
            LabelValue(T("Delete selected", "删除选中项"), T("Del / Backspace when search is empty", "Del / Backspace（搜索框为空）"))
        }));

        var languageOptions = new List<Option<AppLanguage>>
        {
            new(AppLanguage.System, T("System", "跟随系统")),
            new(AppLanguage.ChineseSimplified, T("Chinese (Simplified)", "简体中文")),
            new(AppLanguage.English, T("English", "英文"))
        };
        _languageBox.DisplayMemberPath = nameof(Option<AppLanguage>.Label);
        _languageBox.ItemsSource = languageOptions;
        _languageBox.SelectedItem = languageOptions.First(x => x.Value == _settings.Language);
        _languageBox.SelectionChanged += (_, _) =>
        {
            if (_languageBox.SelectedItem is Option<AppLanguage> option)
            {
                _settings.Language = option.Value;
                Save(T("Language preference saved.", "语言设置已保存。"));
            }
        };

        var positionOptions = new List<Option<PanelPosition>>
        {
            new(PanelPosition.Bottom, T("Bottom", "底部")),
            new(PanelPosition.Top, T("Top", "顶部")),
            new(PanelPosition.Left, T("Left", "左侧")),
            new(PanelPosition.Right, T("Right", "右侧")),
            new(PanelPosition.Center, T("Center", "居中")),
            new(PanelPosition.Cursor, T("Follow cursor", "跟随鼠标"))
        };
        _positionBox.DisplayMemberPath = nameof(Option<PanelPosition>.Label);
        _positionBox.ItemsSource = positionOptions;
        _positionBox.SelectedItem = positionOptions.First(x => x.Value == _settings.PanelPosition);
        _positionBox.SelectionChanged += (_, _) =>
        {
            if (_positionBox.SelectedItem is Option<PanelPosition> option)
            {
                _settings.PanelPosition = option.Value;
                Save(T("Panel position saved.", "面板位置已保存。"));
            }
        };

        _heightSlider.Minimum = 160;
        _heightSlider.Maximum = 600;
        _heightSlider.StepFrequency = 10;
        _heightSlider.Value = Math.Clamp(_settings.BarHeight, 160, 600);
        _heightSlider.ValueChanged += (_, e) =>
        {
            _settings.BarHeight = e.NewValue;
            Save(T($"Bar height: {(int)e.NewValue}px", $"横条高度：{(int)e.NewValue}px"));
        };

        _animationSlider.Minimum = 0.6;
        _animationSlider.Maximum = 2.4;
        _animationSlider.StepFrequency = 0.1;
        _animationSlider.Value = Math.Clamp(_settings.AnimationBounciness, 0.6, 2.4);
        _animationSlider.ValueChanged += (_, e) =>
        {
            _settings.AnimationBounciness = e.NewValue;
            Save(T($"Animation bounciness: {e.NewValue:F1}", $"动画弹性：{e.NewValue:F1}"));
        };

        _acrylicToggle.OnContent = T("On", "开");
        _acrylicToggle.OffContent = T("Off", "关");
        _acrylicToggle.IsOn = _settings.PanelAcrylicEnabled;
        _acrylicToggle.Toggled += (_, _) =>
        {
            _settings.PanelAcrylicEnabled = _acrylicToggle.IsOn;
            _opacitySlider.IsEnabled = _acrylicToggle.IsOn;
            Save(_acrylicToggle.IsOn
                ? T("Frosted glass enabled.", "已开启毛玻璃。")
                : T("Frosted glass disabled.", "已关闭毛玻璃。"));
        };

        _opacitySlider.Minimum = AppSettings.MinPanelOpacity * 100;
        _opacitySlider.Maximum = AppSettings.MaxPanelOpacity * 100;
        _opacitySlider.StepFrequency = 5;
        _opacitySlider.Value = Math.Clamp(_settings.PanelOpacity, AppSettings.MinPanelOpacity, AppSettings.MaxPanelOpacity) * 100;
        _opacitySlider.IsEnabled = _settings.PanelAcrylicEnabled;
        _opacitySlider.ValueChanged += (_, e) =>
        {
            _settings.PanelOpacity = e.NewValue / 100.0;
            Save(T($"Panel opacity: {(int)e.NewValue}%", $"面板不透明度：{(int)e.NewValue}%"));
        };

        var compactCards = new ToggleSwitch { IsOn = _settings.CompactCards,
            OnContent = T("On", "开"), OffContent = T("Off", "关") };
        compactCards.Toggled += (_, _) =>
        {
            _settings.CompactCards = compactCards.IsOn;
            Save(T("Card density saved.", "卡片密度已保存。"));
        };

        panel.Children.Add(Section(T("Panel", "面板"), new UIElement[]
        {
            LabeledControl(T("Language", "语言"), _languageBox),
            LabeledControl(T("Position", "位置"), _positionBox),
            LabeledControl(T("Compact cards", "紧凑卡片"), compactCards),
            LabeledControl(T("Top / bottom bar height", "顶部/底部横条高度"), _heightSlider),
            LabeledControl(T("Animation bounciness", "动画弹性"), _animationSlider),
            LabeledControl(T("Frosted glass", "毛玻璃"), _acrylicToggle),
            LabeledControl(T("Opacity", "不透明度"), _opacitySlider),
            new TextBlock
            {
                Text = T(
                    "Lower is more see-through. Windows falls back to a solid panel when transparency effects are turned off.",
                    "数值越低越通透。当系统关闭透明效果时，面板会自动回退为纯色。"),
                TextWrapping = TextWrapping.Wrap,
                FontSize = 12,
                Foreground = ThemeBrushes.TertiaryText
            }
        }));

        _historyLimitBox.Minimum = 20;
        _historyLimitBox.Maximum = 2000;
        _historyLimitBox.SmallChange = 20;
        _historyLimitBox.Value = _settings.HistoryLimit;
        _historyLimitBox.ValueChanged += (_, e) =>
        {
            if (!double.IsNaN(e.NewValue))
            {
                _settings.HistoryLimit = (int)e.NewValue;
                Save(T($"History limit: {_settings.HistoryLimit}", $"历史条数上限：{_settings.HistoryLimit}"));
            }
        };

        _clearHistoryButton.Content = T("Clear All History", "清空全部历史");
        _clearHistoryButton.Click += async (_, _) => await ConfirmAndClearAsync();
        _ageDays.Header = T("Older than 30 days", "早于 30 天的记录");
        _ageDays.ValueChanged += async (_, _) => await RefreshAgePreviewAsync(debounce: true);
        _deleteOlder.Content = T("Delete matching items", "删除符合条件的记录");
        _deleteOlder.Click += async (_, _) =>
        {
            if (_agePreview is { Count: > 0 } preview) { await ConfirmAndClearAsync(preview); }
        };

        panel.Children.Add(Section(T("History", "历史"), new UIElement[]
        {
            LabeledControl(T("Limit", "上限"), _historyLimitBox),
            _ageDays, _ageCount, _deleteOlder,
            _clearHistoryButton
        }));

        panel.Children.Add(BuildStorageSection());

        panel.Children.Add(Section(T("About", "关于"), new UIElement[]
        {
            LabelValue(T("Version", "版本"), typeof(SettingsWindow).Assembly.GetName().Version!.ToString(3)),
            new TextBlock
            {
                Text = T(
                    "Native Windows version of Paster. Clipboard data is stored locally only.",
                    "Paster 的 Windows 原生版本。剪贴板数据仅保存在本地。"),
                TextWrapping = TextWrapping.Wrap,
                Foreground = ThemeBrushes.PrimaryText
            }
        }));

        // Wording lifted from the macOS Localizable.strings (about.donate / about.paypal /
        // about.wechat / about.alipay) so both platforms say the same thing.
        var donate = new List<UIElement>
        {
            new TextBlock
            {
                Text = T(
                    "If you find Paster useful, consider buying the author a coffee \u2615\uFE0F",
                    "如果觉得好用，欢迎请作者喝杯咖啡 \u2615\uFE0F"),
                TextWrapping = TextWrapping.Wrap,
                Foreground = ThemeBrushes.PrimaryText
            },
            new HyperlinkButton
            {
                Content = T("Support via PayPal", "使用 PayPal 支持"),
                NavigateUri = new Uri("https://www.paypal.com/paypalme/yinxu0619")
            }
        };
        donate.Add(BuildDonateContent());
        panel.Children.Add(Section(T("Support the Author", "赞赏支持"), donate));

        _statusText.Text = T("Settings are saved automatically.", "设置会自动保存。");
        _statusText.Foreground = ThemeBrushes.SecondaryText;
        panel.Children.Add(_statusText);

        return root;
    }

    // MARK: - Storage

    /// <summary>
    /// Database size and reclaimable space, row / image counts with blob totals, the decoded
    /// thumbnail cache, and the compact / clear-cache / reveal actions.
    /// </summary>
    private Border BuildStorageSection()
    {
        foreach (var text in new[] { _storageFileText, _storageItemsText, _storageCacheText })
        {
            text.TextWrapping = TextWrapping.Wrap;
            text.Foreground = ThemeBrushes.PrimaryText;
        }
        _storageFileText.Text = T("Reading storage statistics…", "正在读取存储统计…");

        _compactButton.Content = T("Compact Storage", "整理存储");
        _compactButton.Click += async (_, _) => await CompactStorageAsync();

        _clearCacheButton.Content = T("Clear Decoded Cache", "清空解码缓存");
        _clearCacheButton.IsEnabled = false;
        _clearCacheButton.Click += (_, _) =>
        {
            _clearPreviewCache?.Invoke();
            RefreshCacheText();
            _statusText.Text = T("Decoded thumbnail cache cleared.", "已清空解码缓存。");
        };

        var revealButton = new Button { Content = T("Show in Explorer", "在资源管理器中显示") };
        revealButton.Click += (_, _) => RevealDatabase();

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        buttons.Children.Add(_compactButton);
        buttons.Children.Add(_clearCacheButton);
        buttons.Children.Add(revealButton);

        return Section(T("Storage", "存储"), new UIElement[]
        {
            _storageFileText,
            _storageItemsText,
            _storageCacheText,
            buttons,
            new TextBlock
            {
                Text = T(
                    "Compacting reclaims space left behind by deleted items. It also runs automatically at launch when a lot of space is free.",
                    "整理会回收删除记录后留下的空闲空间。启动时若空闲空间较多也会自动整理。"),
                TextWrapping = TextWrapping.Wrap,
                FontSize = 12,
                Foreground = ThemeBrushes.TertiaryText
            }
        });
    }

    private async Task RefreshStorageStatsAsync()
    {
        try
        {
            var stats = await _viewModel.Database.GetStorageStatsAsync();
            _storageFileText.Text = T(
                $"Database file: {FormatBytes(stats.FileBytes)} ({FormatBytes(stats.ReclaimableBytes)} reclaimable)",
                $"数据文件：{FormatBytes(stats.FileBytes)}（可回收 {FormatBytes(stats.ReclaimableBytes)}）");
            _storageItemsText.Text = T(
                $"{stats.ItemCount} items · {stats.ImageCount} images (originals {FormatBytes(stats.ImageBytes)}, thumbnails {FormatBytes(stats.ThumbnailBytes)})",
                $"{stats.ItemCount} 条记录 · {stats.ImageCount} 张图片（原图 {FormatBytes(stats.ImageBytes)} · 缩略图 {FormatBytes(stats.ThumbnailBytes)}）");
        }
        catch (Exception ex)
        {
            AppLog.Error("Could not read storage statistics.", ex);
            _storageFileText.Text = T("Storage statistics are unavailable.", "存储统计不可用。");
            _storageItemsText.Text = string.Empty;
        }

        RefreshCacheText();
    }

    private void RefreshCacheText()
    {
        var count = _previewCacheCount?.Invoke() ?? 0;
        _storageCacheText.Text = T($"Decoded thumbnail cache: {count} images", $"已解码缩略图缓存：{count} 张");
        _clearCacheButton.IsEnabled = count > 0;
    }

    private async Task CompactStorageAsync()
    {
        if (_compacting)
        {
            return;
        }

        _compacting = true;
        _compactButton.IsEnabled = false;
        try
        {
            var freed = await _viewModel.Database.CompactAsync();
            _statusText.Text = freed > 0
                ? T($"Freed {FormatBytes(freed)}.", $"已释放 {FormatBytes(freed)}。")
                : T("Nothing to reclaim.", "没有可回收的空间。");
        }
        catch (Exception ex)
        {
            AppLog.Error("Storage compaction failed.", ex);
            _statusText.Text = T("Compaction failed. Please try again later.", "整理失败，请稍后重试。");
        }
        finally
        {
            _compacting = false;
            _compactButton.IsEnabled = true;
            await RefreshStorageStatsAsync();
        }
    }

    private void RevealDatabase()
    {
        try
        {
            Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{_viewModel.Database.DatabasePath}\"")
            {
                UseShellExecute = false
            });
        }
        catch (Exception ex)
        {
            AppLog.Error("Could not open the storage folder.", ex);
        }
    }

    private static string FormatBytes(long bytes)
    {
        string[] units = ["B", "KB", "MB", "GB"];
        double value = bytes;
        var unit = 0;
        while (value >= 1024 && unit < units.Length - 1)
        {
            value /= 1024;
            unit++;
        }

        return unit == 0 ? $"{bytes} B" : $"{value:0.#} {units[unit]}";
    }

    private async Task RefreshAgePreviewAsync(bool debounce = false)
    {
        int revision = ++_ageRevision;
        int days = (int)_ageDays.Value;
        _agePreview = null;
        _deleteOlder.IsEnabled = false;
        _ageDays.Header = T($"Older than {days} days", $"早于 {days} 天的记录");
        _ageCount.Text = T("Counting…", "正在统计…");
        try
        {
            if (debounce) { await Task.Delay(100); }
            if (revision != _ageRevision) { return; }
            var cutoff = DateTimeOffset.UtcNow.AddDays(-days);
            int count = await _viewModel.Database.CountUnpinnedBeforeAsync(cutoff);
            if (revision != _ageRevision) { return; }
            _agePreview = (cutoff, days, count);
            _ageCount.Text = T($"{count} unpinned items", $"符合条件的未置顶记录：{count} 条");
            _deleteOlder.IsEnabled = count > 0;
        }
        catch (Exception ex)
        {
            AppLog.Error("Could not count older history.", ex);
            if (revision == _ageRevision) { _ageCount.Text = T("Could not count matching items.", "读取记录数失败"); }
        }
    }

    private async Task ConfirmAndClearAsync((DateTimeOffset Cutoff, int Days, int Count)? older = null)
    {
        // Re-entry would throw: WinUI allows only one ContentDialog per XamlRoot at a time.
        if (_confirmingClear)
        {
            return;
        }

        var dialog = new ContentDialog
        {
            XamlRoot = _clearHistoryButton.XamlRoot,
            RequestedTheme = _clearHistoryButton.ActualTheme,
            Title = older.HasValue ? _deleteOlder.Content : ClearHistoryPrompt.Title(IsChinese),
            Content = new TextBlock
            {
                Text = older is { } preview
                    ? T($"Delete {preview.Count} unpinned items older than {preview.Days} days? This cannot be undone.",
                        $"删除 {preview.Days} 天前的 {preview.Count} 条未置顶记录？此操作不可撤销。")
                    : ClearHistoryPrompt.Body(IsChinese),
                TextWrapping = TextWrapping.Wrap,
                Foreground = ThemeBrushes.PrimaryText
            },
            PrimaryButtonText = older.HasValue ? T("Delete", "删除") : ClearHistoryPrompt.Confirm(IsChinese),
            CloseButtonText = ClearHistoryPrompt.Cancel(IsChinese),
            DefaultButton = ContentDialogButton.Close
        };

        _confirmingClear = true;
        try
        {
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) { return; }
            if (older is { } selection)
            {
                int deleted = await _viewModel.DeleteUnpinnedBeforeAsync(selection.Cutoff);
                _statusText.Text = T($"Deleted {deleted} items.", $"已删除 {deleted} 条记录。");
            }
            else
            {
                await _viewModel.ClearAllAsync();
                _statusText.Text = ClearHistoryPrompt.Done(IsChinese);
            }
            await RefreshStorageStatsAsync();
            await RefreshAgePreviewAsync();
        }
        catch (Exception ex)
        {
            AppLog.Error("Could not complete history cleanup.", ex);
            _statusText.Text = T("Could not complete cleanup. Please try again.", "清理未完成，请重试。");
            await RefreshAgePreviewAsync();
        }
        finally
        {
            _confirmingClear = false;
        }

    }

    /// <summary>
    /// Click-to-record button, mirroring HotKeyRecorder.swift on macOS: the button shows the
    /// current combination, a click arms it, the next chord with at least one modifier commits,
    /// and Esc cancels.
    /// </summary>
    private void BuildHotKeyRecorder()
    {
        _hotKeyButton.MinWidth = 150;
        _hotKeyButton.IsEnabled = _hotKeys is not null;
        ShowCurrentHotKey();

        _hotKeyButton.Click += (_, _) =>
        {
            if (_recordingHotKey)
            {
                StopRecording();
                return;
            }

            _recordingHotKey = true;
            _hotKeyButton.Content = T("Press a shortcut...", "请按下快捷键...");
            _statusText.Text = T("Waiting for a shortcut. Esc cancels.", "等待快捷键输入，按 Esc 取消。");
        };

        // PreviewKeyDown rather than KeyDown: Alt and Tab chords are consumed by the framework's
        // own handling before they reach the bubbling event.
        _hotKeyButton.PreviewKeyDown += HotKeyButton_PreviewKeyDown;
        _hotKeyButton.LostFocus += (_, _) =>
        {
            if (_recordingHotKey)
            {
                StopRecording();
            }
        };
    }

    private void HotKeyButton_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (!_recordingHotKey || _hotKeys is null)
        {
            return;
        }

        e.Handled = true;
        if (e.Key == VirtualKey.Escape)
        {
            StopRecording();
            _statusText.Text = T("Shortcut unchanged.", "快捷键未更改。");
            return;
        }

        // Modifiers alone are not a shortcut; keep waiting for the key they are modifying.
        if (HotKey.IsModifierKey(e.Key))
        {
            return;
        }

        var modifiers = HotKey.CurrentModifiers();
        var virtualKey = (int)e.Key;
        if (!HotKey.HasModifier(modifiers))
        {
            _statusText.Text = T(
                "A global shortcut needs at least one of Ctrl, Alt, Shift or Win.",
                "全局快捷键至少需要 Ctrl、Alt、Shift 或 Win 中的一个。");
            return;
        }

        var description = HotKey.Describe(modifiers, virtualKey, IsChinese);
        if (_hotKeys.Apply(modifiers, virtualKey))
        {
            _settings.HotKeyVirtualKey = virtualKey;
            _settings.HotKeyModifiers = modifiers;
            StopRecording();
            Save(T($"Shortcut set to {description}.", $"快捷键已设为 {description}。"));
            return;
        }

        // Apply() has already put the previous combination back, so the settings values are still
        // the working ones and must not be overwritten.
        var current = HotKey.Describe(_hotKeys.ActiveModifiers, _hotKeys.ActiveVirtualKey, IsChinese);
        StopRecording();
        _statusText.Text = T(
            $"{description} is already in use by another app (Windows error {_hotKeys.LastError}). Still using {current}.",
            $"{description} 已被其他应用占用（Windows 错误 {_hotKeys.LastError}）。仍使用 {current}。");
    }

    private void StopRecording()
    {
        _recordingHotKey = false;
        ShowCurrentHotKey();
    }

    private void ShowCurrentHotKey() =>
        _hotKeyButton.Content = HotKey.Describe(_settings.HotKeyModifiers, _settings.HotKeyVirtualKey, IsChinese);

    private void LaunchAtLogin_Toggled(object sender, RoutedEventArgs e)
    {
        if (_suppressLaunchAtLoginToggle)
        {
            return;
        }

        var desired = _launchAtLoginToggle.IsOn;
        if (StartupService.TryApply(desired))
        {
            _settings.LaunchAtLogin = desired;
            Save(desired
                ? T("Launch at login enabled.", "已开启开机启动。")
                : T("Launch at login disabled.", "已关闭开机启动。"));
            return;
        }

        _suppressLaunchAtLoginToggle = true;
        _launchAtLoginToggle.IsOn = !desired;
        _suppressLaunchAtLoginToggle = false;
        _statusText.Text = T(
            $"Could not update launch at login: {StartupService.LastError}",
            $"无法更新开机启动：{StartupService.LastError}");
    }

    /// <summary>
    /// A fresh clone may not have the donation images, so show a note rather than a broken frame
    /// when they are absent.
    /// </summary>
    private UIElement BuildDonateContent()
    {
        var donateDir = Path.Combine(AppContext.BaseDirectory, "Assets", "Donate");
        var codes = new (string Title, string Path)[]
        {
            (T("WeChat Pay", "微信支付"), Path.Combine(donateDir, "donate_wechat.png")),
            (T("Alipay", "支付宝"), Path.Combine(donateDir, "donate_alipay.png"))
        }.Where(x => File.Exists(x.Path)).ToArray();

        if (codes.Length == 0)
        {
            return new TextBlock
            {
                Text = T(
                    "Donation QR codes are not bundled with this build. Add donate_wechat.png / donate_alipay.png to Assets\\Donate to show them here.",
                    "此版本未内置赞赏码。将 donate_wechat.png / donate_alipay.png 放入 Assets\\Donate 后即可显示。"),
                TextWrapping = TextWrapping.Wrap,
                Foreground = ThemeBrushes.TertiaryText
            };
        }

        // Star columns rather than fixed widths: the codes then grow and shrink with the window
        // instead of forcing the page to scroll at one particular size.
        var row = new Grid { ColumnSpacing = 12 };
        for (var i = 0; i < codes.Length; i++)
        {
            row.ColumnDefinitions.Add(new ColumnDefinition
            {
                Width = new GridLength(1, GridUnitType.Star),
                MinWidth = DonateCodeMinWidth
            });

            var cell = DonatePreview(codes[i].Title, codes[i].Path);
            Grid.SetColumn(cell, i);
            row.Children.Add(cell);
        }

        return row;
    }

    private static FrameworkElement DonatePreview(string title, string imagePath)
    {
        // Uniform so the code is never distorted, and height-capped so a portrait source card
        // cannot make the section tall enough to need scrolling. Whichever of the two constraints
        // binds first wins, and the aspect ratio is preserved either way.
        var image = new Image
        {
            Stretch = Stretch.Uniform,
            MaxHeight = DonateCodeMaxHeight,
            HorizontalAlignment = HorizontalAlignment.Center
        };

        try
        {
            image.Source = new BitmapImage(new Uri(imagePath));
        }
        catch (Exception ex)
        {
            AppLog.Error($"Donation image '{imagePath}' could not be loaded.", ex);
            return new TextBlock
            {
                Text = title,
                Foreground = ThemeBrushes.TertiaryText
            };
        }

        var stack = new StackPanel { Spacing = 6 };
        stack.Children.Add(new TextBlock
        {
            Text = title,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = ThemeBrushes.PrimaryText,
            HorizontalAlignment = HorizontalAlignment.Center
        });
        stack.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(10),
            // Deliberately white in both themes: a QR needs a light quiet zone, and a dark plate
            // behind a code supplied as a transparent PNG would make it unscannable.
            Background = new SolidColorBrush(Colors.White),
            BorderBrush = ThemeBrushes.CardBorder,
            BorderThickness = new Thickness(1),
            Padding = new Thickness(6),
            Child = image
        });
        return stack;
    }

    private void Save(string status)
    {
        _settings.Save();
        _statusText.Text = status;
        _onSettingsChanged();
    }

    private static Border Section(string title, IEnumerable<UIElement> children)
    {
        var stack = new StackPanel { Spacing = 10 };
        stack.Children.Add(new TextBlock
        {
            Text = title,
            FontSize = 16,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = ThemeBrushes.PrimaryText
        });
        foreach (var child in children)
        {
            stack.Children.Add(child);
        }

        return new Border
        {
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(14),
            Background = ThemeBrushes.SettingsCard,
            BorderBrush = ThemeBrushes.CardBorder,
            BorderThickness = new Thickness(1),
            Child = stack
        };
    }

    private static Grid LabelValue(string label, string value)
    {
        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(new TextBlock { Text = label, Foreground = ThemeBrushes.PrimaryText });
        var valueText = new TextBlock
        {
            Text = value,
            Foreground = ThemeBrushes.SecondaryText
        };
        Grid.SetColumn(valueText, 1);
        grid.Children.Add(valueText);
        return grid;
    }

    private static Grid LabeledControl(string label, Control control)
    {
        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(150) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.Children.Add(new TextBlock
        {
            Text = label,
            VerticalAlignment = VerticalAlignment.Center,
            Foreground = ThemeBrushes.PrimaryText
        });
        Grid.SetColumn(control, 1);
        grid.Children.Add(control);
        return grid;
    }

    private void ConfigureWindow()
    {
        var hwnd = WindowNative.GetWindowHandle(this);
        var windowId = Win32Interop.GetWindowIdFromWindow(hwnd);
        var appWindow = AppWindow.GetFromWindowId(windowId);
        appWindow.Title = T("Paster Settings", "Paster 设置");
        if (AppIcons.WindowIconPath is { } iconPath)
        {
            appWindow.SetIcon(iconPath);
        }

        // Resize takes physical pixels while the content is laid out in DIPs, so a fixed size
        // shrinks the window on a scaled display and clips the donation codes.
        var dpi = NativeMethods.GetDpiForWindow(hwnd);
        var scale = dpi == 0 ? 1.0 : dpi / 96.0;
        appWindow.Resize(new SizeInt32((int)(600 * scale), (int)(900 * scale)));

        // The panel is topmost so that a docked bar can cover the taskbar; without matching that,
        // this window would open underneath the very panel it is configuring.
        if (appWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsAlwaysOnTop = true;
        }
    }

    private string T(string english, string chinese) => IsChinese ? chinese : english;

    private sealed record Option<T>(T Value, string Label);
}
