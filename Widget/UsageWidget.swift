import SwiftUI
import WidgetKit
struct UsageEntry: TimelineEntry { let date: Date; let snapshot: Snapshot }
struct Provider: TimelineProvider {
 func placeholder(in context: Context) -> UsageEntry { UsageEntry(date: .now, snapshot: .demo) }
 func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) { completion(UsageEntry(date: .now, snapshot: context.isPreview ? .demo : Storage.load())) }
 func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
  let snapshot = Storage.loadForWidget()
  let now = Date()
  let interval = max(5, min(60, snapshot.refreshMinutes ?? 5))
  completion(Timeline(entries: [UsageEntry(date: now, snapshot: snapshot)], policy: .after(now.addingTimeInterval(Double(interval * 60)))))
 }
}
struct WidgetView: View {
 @Environment(\.widgetFamily) var family
 let entry: UsageEntry
 var size: CardSize { family == .systemSmall ? .small : family == .systemLarge ? .large : .medium }
 var body: some View {
  Group {
   if family == .systemMedium { MediumWidgetCard(snapshot: entry.snapshot) }
   else { UsageCard(snapshot: entry.snapshot, size: size, fillsContainer: true) }
  }.containerBackground(.ultraThinMaterial, for: .widget).widgetURL(URL(string: "usageglass://settings")!)
 }
}
@main struct UsageWidget: Widget {
 var body: some WidgetConfiguration { StaticConfiguration(kind: "UsageGlass.Next", provider: Provider()) { WidgetView(entry: $0) }.configurationDisplayName("Codex Usage").description("Remaining 5-hour and weekly Codex limits").supportedFamilies([.systemSmall, .systemMedium, .systemLarge]).contentMarginsDisabled() }
}
