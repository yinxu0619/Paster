using Microsoft.Data.Sqlite;
using Paster.Windows.Models;
using Paster.Windows.Services;

var checks = 0;
void Check(bool condition, string message)
{
    if (!condition) { throw new Exception(message); }
    checks++;
}
var root = Path.Combine(Path.GetTempPath(), "PasterRegression-" + Guid.NewGuid());
Directory.CreateDirectory(root);
try
{
    var a = new ClipboardItem { Type = ClipboardItemType.Image, ImageData = [1, 2, 3, 4] };
    var b = new ClipboardItem { Type = ClipboardItemType.Image, ImageData = [4, 3, 2, 1] };
    Check(a.DeduplicationKey != b.DeduplicationKey, "Equal byte lengths do not imply equal images");
    Check(a.DeduplicationKey == new ClipboardItem { Type = ClipboardItemType.Image, ImageData = [1, 2, 3, 4] }.DeduplicationKey,
        "Repeated images must deduplicate");
    var plain = new ClipboardItem { Type = ClipboardItemType.RichText, Text = "hello", Html = "hello" };
    var bold = new ClipboardItem { Type = ClipboardItemType.RichText, Text = "hello", Html = "<b>hello</b>" };
    Check(plain.DeduplicationKey != bold.DeduplicationKey, "HTML formatting must participate in deduplication");
    plain.RtfData = [1, 2];
    bold.Html = plain.Html;
    bold.RtfData = [2, 1];
    Check(plain.DeduplicationKey != bold.DeduplicationKey, "RTF formatting must participate in deduplication");

    var longText = new ClipboardItem { Text = "\n  " + new string('a', 5000) + "  " };
    Check(longText.PreviewSnippet(800) == new string('a', 800), "Card preview skips leading whitespace and stops at the limit");
    Check(new ClipboardItem { Text = "  short \n" }.PreviewSnippet(800) == "short", "Short previews match the trimmed text");
    Check(new ClipboardItem { Text = new string('a', 799) + "😀" }.PreviewSnippet(800) == new string('a', 799),
        "Card preview never splits a surrogate pair");
    Check(new ClipboardItem { Type = ClipboardItemType.Url, Url = "https://example.com/" + new string('x', 900) }
        .PreviewSnippet(800).Length == 800, "Non-text previews are capped too");

    var settingsPath = Path.Combine(root, "settings.json");
    var settings = AppSettings.Load(settingsPath);
    Check(settings.CursorWidth == 680 && settings.CursorHeight == 640 && !settings.CompactCards,
        "Existing installations keep the original floating size and density");
    settings.CursorWidth = 524;
    settings.CursorHeight = 387;
    settings.CompactCards = true;
    settings.PanelPosition = PanelPosition.Cursor;
    settings.Save();
    var restored = AppSettings.Load(settingsPath);
    Check(restored.CursorWidth == 524 && restored.CursorHeight == 387 && restored.CompactCards,
        "Floating size and compact density survive restart");
    Check(restored.PanelPosition == PanelPosition.Cursor, "Cursor setting survives restart");
    restored.SaveCursorResize((524, 387), (602, 418));
    var resized = AppSettings.Load(settingsPath);
    Check((resized.CursorWidth, resized.CursorHeight) == (602, 418), "A captured floating resize persists both axes");
    resized.SaveCursorResize((500, 418), (500, 375));
    resized.SaveCursorResize((500, 375), (500, 375));
    resized = AppSettings.Load(settingsPath);
    Check((resized.CursorWidth, resized.CursorHeight) == (602, 375),
        "A height-only resize or unchanged close on a smaller monitor preserves the preferred width");

    var db = new ClipboardDatabase(Path.Combine(root, "clipboard.db"));
    await db.InitializeAsync();
    await db.AddAsync(a);
    Check(await db.GetLatestDeduplicationKeyAsync() == a.DeduplicationKey, "Persisted fingerprint matches capture");
    await db.AddAsync(b);
    Check((await db.GetItemsAsync()).Count == 2, "Both different equal-sized images remain in history");
    Check((await db.GetItemsAsync()).All(x => x.ImageData is null), "List query must not load original image blobs");
    Check((await db.GetFullItemAsync(a.Id))!.ImageData!.SequenceEqual(a.ImageData!), "Paste hydration preserves original data");

    // Reopen a legacy schema with no digest column and verify the additive migration preserves rows.
    using (var connection = new SqliteConnection($"Data Source={db.DatabasePath}"))
    {
        connection.Open();
        using var command = connection.CreateCommand();
        command.CommandText = "ALTER TABLE ClipboardItems DROP COLUMN ContentDigest";
        command.ExecuteNonQuery();
    }
    var reopened = new ClipboardDatabase(db.DatabasePath);
    await reopened.InitializeAsync();
    Check((await reopened.GetItemsAsync()).Count == 2, "Digest migration must preserve legacy history");
    Check(await reopened.GetLatestDeduplicationKeyAsync() == b.DeduplicationKey, "Legacy images are compared by content");
    await reopened.UpdateImageDataAsync(b.Id, [8, 9, 10], [8]);
    Check(await reopened.GetLatestDeduplicationKeyAsync() != b.DeduplicationKey, "Image migration invalidates stale fingerprints");

    await reopened.TogglePinAsync(a);
    await reopened.EnforceHistoryLimitAsync(1);
    Check((await reopened.GetItemsAsync(limit: 1)).Count == 2, "Pinned rows do not consume history quota");
    await reopened.ClearAsync();
    Check((await reopened.GetItemsAsync()).Single().Id == a.Id, "Clear must keep pinned history");
    await reopened.DeleteAsync(a.Id);
    Check((await reopened.GetItemsAsync()).Count == 0, "Delete removes the selected row");

    var cutoff = new DateTimeOffset(2026, 1, 1, 8, 0, 0, TimeSpan.Zero);
    var older = cutoff.AddSeconds(-1).ToOffset(TimeSpan.FromHours(8));
    var pinnedOld = new ClipboardItem { CreatedAt = older, IsPinned = true };
    var boundary = new ClipboardItem { CreatedAt = cutoff.ToOffset(TimeSpan.FromHours(-5)) };
    var recent = new ClipboardItem { CreatedAt = cutoff.AddSeconds(1) };
    foreach (var item in new[] { pinnedOld, boundary, recent, new ClipboardItem { CreatedAt = older } })
    {
        await reopened.AddAsync(item);
    }
    Check(await reopened.CountUnpinnedBeforeAsync(cutoff) == 1, "Age preview handles UTC offsets and an exclusive cutoff");
    Check(await reopened.DeleteUnpinnedBeforeAsync(cutoff) == 1, "Age deletion matches the preview");
    Check(await reopened.DeleteUnpinnedBeforeAsync(cutoff) == 0, "Repeated cleanup removes no further rows");
    var survivors = (await reopened.GetItemsAsync()).Select(item => item.Id).ToHashSet();
    Check(survivors.SetEquals(new[] { pinnedOld.Id, boundary.Id, recent.Id }), "Pinned and recent rows survive cleanup");
    foreach (var id in survivors) { await reopened.DeleteAsync(id); }

    await Task.WhenAll(Enumerable.Range(0, 20).Select(i => reopened.AddAsync(new ClipboardItem { Text = $"item {i}" })));
    Check((await reopened.GetItemsAsync()).Count == 20, "Concurrent requests serialize without losing records");
    using var cancellation = new CancellationTokenSource();
    cancellation.Cancel();
    try { await reopened.GetItemsAsync(cancellationToken: cancellation.Token); throw new Exception("Cancellation was ignored"); }
    catch (OperationCanceledException) { checks++; }
    Check((await reopened.GetItemsAsync()).Count == 20, "Cancellation releases the database queue");

    // Hold a write lock: issuing another write must return promptly to its UI caller.
    using (var connection = new SqliteConnection($"Data Source={db.DatabasePath}"))
    {
        connection.Open();
        using var transaction = connection.BeginTransaction();
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "UPDATE ClipboardItems SET Text = Text";
        command.ExecuteNonQuery();
        var clock = System.Diagnostics.Stopwatch.StartNew();
        var pending = reopened.AddAsync(new ClipboardItem { Text = "after lock" });
        Check(clock.ElapsedMilliseconds < 500, "Database lock waits must not block the calling thread");
        await Task.Delay(100);
        Check(!pending.IsCompleted, "Write really waits for the database lock");
        transaction.Commit();
        await pending;
    }
    // Storage statistics and compaction behind the Settings storage section.
    var big = new byte[300 * 1024];
    Array.Fill(big, (byte)7);
    var imageIds = new List<Guid>();
    for (var i = 0; i < 12; i++)
    {
        var image = new ClipboardItem { Type = ClipboardItemType.Image, ImageData = big, ThumbnailData = [1, 2, 3] };
        imageIds.Add(image.Id);
        await reopened.AddAsync(image);
    }
    var stats = await reopened.GetStorageStatsAsync();
    Check(stats.ImageCount == 12 && stats.ImageBytes == 12L * big.Length && stats.ThumbnailBytes == 36,
        "Storage statistics count images and sum blob sizes in SQL");
    Check(stats.ItemCount == (await reopened.GetItemsAsync()).Count, "Storage statistics count every row");
    Check(stats.FileBytes > stats.ImageBytes, "File size includes stored blobs");
    foreach (var id in imageIds.Skip(2)) { await reopened.DeleteAsync(id); }
    var afterDelete = await reopened.GetStorageStatsAsync();
    Check(afterDelete.ImageCount == 2 && afterDelete.ReclaimableBytes > 0, "Deleted rows leave reclaimable pages");
    Check(await reopened.CompactIfWorthwhileAsync() == 0 && (await reopened.GetStorageStatsAsync()).ReclaimableBytes > 0,
        "Automatic compaction skips small amounts of free space");
    var freed = await reopened.CompactAsync();
    Check(freed > 0, "Compaction shrinks the database files");
    var compacted = await reopened.GetStorageStatsAsync();
    Check(compacted.ReclaimableBytes == 0 && compacted.FileBytes < afterDelete.FileBytes, "Compaction reclaims free pages");
    Check((await reopened.GetFullItemAsync(imageIds[0]))!.ImageData!.SequenceEqual(big), "Data survives compaction");
    await reopened.AddAsync(new ClipboardItem { Text = "after compaction" });
    Check((await reopened.GetItemsAsync()).Count == stats.ItemCount - 10 + 1, "Database keeps working after compaction");
    Check(await reopened.CompactIfWorthwhileAsync(force: true) >= 0, "Forced compaction runs after migrations");

    Console.WriteLine($"PASS: {checks} Windows core regression checks");
}
finally
{
    SqliteConnection.ClearAllPools();
    Directory.Delete(root, recursive: true);
}
