import SwiftUI
enum CardSize: String, CaseIterable { case small = "Small", medium = "Medium", large = "Large"
 var width: CGFloat { self == .small ? 190 : 380 }
 var height: CGFloat { self == .large ? 380 : 190 }
}
struct UsageCard: View {
 let snapshot: Snapshot
 var size: CardSize = .medium
 var fillsContainer = false
 var refreshing = false
 var refresh: (() -> Void)?
 var settings: (() -> Void)?
 private let green = Color(red: 0.24, green: 0.48, blue: 0.30)
 private var compact: Bool { size != .large }
 private var primary: Quota { snapshot.quotas.first { $0.windowMinutes == 300 } ?? Quota(name: "5-hour", note: "Waiting for sync", windowMinutes: 300) }
 private var weekly: Quota { snapshot.quotas.first { $0.windowMinutes == 10080 } ?? Quota(name: "Weekly", note: "Waiting for sync", windowMinutes: 10080) }
 private var fresh: Bool { snapshot.updated.map { Date().timeIntervalSince($0) < 1800 } ?? false }
 var body: some View {
  VStack(alignment: .leading, spacing: size == .small ? 4 : compact ? 3 : 10) {
   header
   if size == .small { smallContent }
   else {
    VStack(spacing: compact ? 4 : 12) {
     quotaRow(primary)
     Divider().overlay(.white.opacity(0.2))
     quotaRow(weekly)
    }.padding(.horizontal, compact ? 8 : 12).padding(.vertical, compact ? 4 : 12).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: compact ? 12 : 18))
   }
   if size == .large { resetSection }
   Spacer(minLength: 0)
   footer
  }
  .padding(size == .small ? 12 : size == .large ? 18 : 14)
  .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  .frame(width: fillsContainer ? nil : size.width, height: fillsContainer ? nil : (size == .medium ? 176 : size.height))
  .environment(\.locale, Locale(identifier: "en_US"))
  .symbolRenderingMode(.hierarchical)
 }
 private var header: some View {
  HStack(spacing: 7) {
   Image(systemName: "chevron.left.forwardslash.chevron.right")
    .resizable().scaledToFit()
    .frame(width: compact ? 11 : 14, height: compact ? 9 : 12)
    .foregroundStyle(.white.opacity(0.95))
    .frame(width: compact ? 18 : 24, height: compact ? 18 : 24)
    .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: compact ? 5 : 7))
   if size != .small { Text("Codex Usage").font(.system(size: compact ? 12 : 15, weight: .semibold)) }
   Spacer(minLength: 2)
   Image(systemName: fresh ? "checkmark.circle" : "clock")
    .font(.system(size: compact ? 11 : 14)).foregroundStyle(fresh ? green : .secondary)
    .accessibilityLabel(fresh ? "Up to date" : "Waiting for sync or stale data")
   if let settings { Button(action: settings) { Image(systemName: "gearshape").frame(width: 26, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).help("设置") }
   else if fillsContainer { Link(destination: URL(string: "usageglass://settings")!) { Image(systemName: "gearshape") }.buttonStyle(.plain).accessibilityLabel("Settings") }
  }.font(.system(size: compact ? 11 : 14)).lineLimit(1)
   .frame(height: compact ? 18 : 24, alignment: .center)
 }
 private var smallContent: some View {
  VStack(alignment: .leading, spacing: 3) {
   Text(percent(primary))
    .font(.system(size: fillsContainer ? 28 : 36, weight: .bold, design: .rounded))
    .foregroundStyle(green).monospacedDigit().lineLimit(1)
   Label("5-hour remaining", systemImage: "clock")
    .font(.system(size: 9, weight: .medium)).lineLimit(1)
   GeometryReader { geometry in
    ZStack(alignment: .leading) {
     Capsule().fill(.primary.opacity(0.20))
     if let remaining = primary.remaining {
      Capsule().fill(green)
       .frame(width: max(0, geometry.size.width) * min(100, max(0, remaining))/100)
     }
    }
   }.frame(height: 5).padding(.vertical, 1)
   HStack(alignment: .top, spacing: 7) {
    VStack(alignment: .leading, spacing: 3) {
     Label("Weekly", systemImage: "calendar")
      .font(.system(size: 9)).foregroundStyle(.secondary)
     Text(percent(weekly)).foregroundStyle(green)
      .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
    }.frame(maxWidth: .infinity, alignment: .leading)
    Rectangle().fill(.primary.opacity(0.14)).frame(width: 0.5, height: 27)
    VStack(alignment: .leading, spacing: 3) {
     Label("Reset", systemImage: "clock")
      .font(.system(size: 9)).foregroundStyle(.secondary)
     resetText(primary)
      .font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
    }.frame(maxWidth: .infinity, alignment: .leading)
   }.lineLimit(1).minimumScaleFactor(0.8)
    .padding(.horizontal, 7).padding(.vertical, 5)
    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
  }.frame(maxWidth: .infinity, alignment: .leading)
 }
 private func quotaRow(_ quota: Quota) -> some View {
  VStack(alignment: .leading, spacing: compact ? 2 : 6) {
   HStack {
    Label(quota.windowMinutes == 10080 ? "Weekly window" : "5-hour window", systemImage: quota.windowMinutes == 10080 ? "calendar" : "clock").fontWeight(.medium)
    Spacer()
    Text(percent(quota) + " remaining").fontWeight(.semibold).foregroundStyle(green)
   }.font(.system(size: compact ? (fillsContainer ? 10 : 12) : 13))
   GeometryReader { g in
    ZStack(alignment: .leading) {
     Capsule().fill(.primary.opacity(0.18))
     if let remaining = quota.remaining { Capsule().fill(green).frame(width: max(0, g.size.width) * min(100, max(0, remaining))/100) }
    }
   }.frame(height: compact ? 6 : 8)
   HStack(spacing: 3) {
    Text(quota.remaining.map { "\(Int((100-$0).rounded()))% used" } ?? "Unavailable")
    Spacer(minLength: 2)
    Image(systemName: quota.windowMinutes == 10080 ? "calendar" : "clock")
    if quota.windowMinutes == 10080, let reset = quota.reset {
     Text(reset, format: .dateTime.weekday(.abbreviated).hour().minute())
    } else { resetText(quota) }
   }.font(.system(size: compact ? (fillsContainer ? 8 : 10) : 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
  }
 }
 @ViewBuilder private func resetText(_ quota: Quota) -> some View {
  if let reset = quota.reset, reset > Date() { Text(reset, style: .timer).monospacedDigit() }
  else { Text(quota.reset == nil ? "—" : "Updating") }
 }
 private var resetSection: some View {
  Link(destination: URL(string: "usageglass://resets")!) {
   HStack(spacing: 10) {
    Image(systemName: "arrow.counterclockwise.circle").font(.system(size: 22)).foregroundStyle(green)
    VStack(alignment: .leading, spacing: 4) {
     Text("Usage limit reset").font(.system(size: 13, weight: .semibold))
     Text(snapshot.resetCredits?.availableCount.map { "\($0) available · View options" } ?? "Availability not reported")
      .font(.system(size: 10)).foregroundStyle(.secondary)
    }
    Spacer(minLength: 2)
    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
   }.padding(10).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
  }.buttonStyle(.plain)
 }
 private var footer: some View {
  HStack(spacing: compact ? 4 : 8) {
   Image(systemName: "person.crop.circle").accessibilityLabel("Account")
   Text(tierLabel).fontWeight(.medium).lineLimit(1)
   Spacer(minLength: 2)
   if fillsContainer {
    Text(snapshot.updated.map { date in
     let format = DateFormatter()
     format.locale = Locale(identifier: "en_US_POSIX")
     format.dateFormat = size == .small ? "HH:mm" : "MM-dd HH:mm:ss"
     return (size == .small ? "刷新 " : "上次刷新 ") + format.string(from: date)
    } ?? "尚未同步")
    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    if size != .small { Spacer(minLength: 2) }
   }
   if let credits = snapshot.credits, size != .small {
    Image(systemName: "creditcard"); Text(credits).lineLimit(1)
   } else if size != .small && !fillsContainer {
    Text(snapshot.updated.map { "Updated " + $0.formatted(date: .omitted, time: .shortened) } ?? "Not synced").foregroundStyle(.secondary)
   }
   if let refresh { Button(action: refresh) { Image(systemName: refreshing ? "hourglass" : "arrow.clockwise").frame(width: 26, height: 22).contentShape(Rectangle()) }.help("立即刷新").buttonStyle(.plain).disabled(refreshing) }
  }.font(.system(size: size == .large ? 13 : (fillsContainer ? 9 : 11))).padding(.horizontal, size == .large ? 12 : 0).padding(.vertical, size == .large ? 8 : 0)
   .background(Color.primary.opacity(size == .large ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 14))
 }
 private var tierLabel: String {
  switch snapshot.tier {
  case "未连接": return "Not connected"
  case "未知": return "Unknown"
  case "同步异常": return "Sync error"
  default: return snapshot.tier.replacingOccurrences(of: " · 示例", with: " · Demo").capitalized
  }
 }
 private func percent(_ quota: Quota) -> String { quota.remaining.map { "\(Int($0.rounded()))%" } ?? "—" }
}
struct GlassSurface: ViewModifier {
 func body(content: Content) -> some View {
  if #available(macOS 26.0, *) { content.glassEffect(.regular.tint(.white.opacity(0.12)), in: .rect(cornerRadius: 26)) }
  else { content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 26)) }
 }
}
struct MediumWidgetCard: View {
 let snapshot: Snapshot
 @Environment(\.colorScheme) private var scheme
 private func time(_ date: Date, _ pattern: String) -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "zh_CN")
  f.dateFormat = pattern
  return f.string(from: date)
 }
 var body: some View {
  GeometryReader { bounds in
   let tight = bounds.size.height < 156
   VStack(spacing: 0) {
    HStack(spacing: 6) {
     Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 10, weight: .bold))
      .frame(width: 21,height: 19).background(.primary.opacity(0.1),in:RoundedRectangle(cornerRadius:6))
     Text("Codex Usage").font(.system(size: 14, weight: .bold, design: .rounded))
     Text(snapshot.tier.capitalized).font(.system(size: 10, weight: .semibold)).padding(.horizontal,7).padding(.vertical,2).background(.primary.opacity(0.09),in:Capsule())
     Spacer()
     Link(destination: URL(string:"usageglass://settings")!) {
      Image(systemName:"gearshape").frame(width:22,height:20)
     }.buttonStyle(.plain).accessibilityLabel("设置")
    }
    Spacer(minLength: 2)
    row(300, "5 小时", "clock", tight)
    Spacer(minLength: 3)
    row(10080, "每周", "calendar", tight)
    Spacer(minLength: 4)
    HStack(spacing: 5) {
     Image(systemName:"arrow.triangle.2.circlepath")
     Text(snapshot.updated.map { "上次刷新 " + time($0,"MM-dd HH:mm:ss") } ?? "尚未同步").monospacedDigit()
     Spacer()
     if let credits = snapshot.credits {
      Image(systemName: "creditcard")
      Text(credits)
     }
    }.font(.system(size: 11,weight: .medium)).foregroundStyle(.primary.opacity(0.82))
   }.lineLimit(1).minimumScaleFactor(0.8)
    .padding(.horizontal,16).padding(.vertical,tight ? 9 : 13)
    .frame(width:bounds.size.width,height:bounds.size.height)
  }
 }
 private func row(_ minutes: Int,_ title: String,_ icon: String,_ tight: Bool) -> some View {
  let quota = snapshot.quotas.first { $0.windowMinutes == minutes }
  let left = quota?.remaining
  let tint: Color = minutes == 300 ? (scheme == .dark ? .mint : Color(red:0.02,green:0.50,blue:0.39)) : (scheme == .dark ? Color(red:0.62,green:0.69,blue:1) : .indigo)
  return VStack(spacing: 3) {
   HStack(spacing: 5) {
    Image(systemName: icon).frame(width: 15)
    Text(title).fontWeight(.semibold)
    Spacer(minLength: 4)
    if let reset = quota?.reset {
     HStack(spacing: 3) {
      if minutes == 300 && reset > Date() {
       Text(reset,style:.timer).monospacedDigit().multilineTextAlignment(.trailing).frame(width: 54)
       Text("后重置").fixedSize()
      } else { Text(time(reset,"M月d日 HH:mm") + " 重置") }
     }.font(.system(size:11,weight:.medium)).foregroundStyle(.primary.opacity(0.78))
    }
    Spacer(minLength: 4)
    Text("剩余").font(.system(size:10,weight:.medium))
    Text(left.map { String(Int($0.rounded())) + "%" } ?? "—")
     .font(.system(size:tight ? 19 : 22,weight:.bold,design:.rounded)).monospacedDigit().frame(width:64,alignment:.trailing)
   }.font(.system(size:13))
   GeometryReader { g in
    Capsule().fill(.primary.opacity(0.13)).overlay(alignment:.leading) {
     if let left { Capsule().fill(tint).frame(width:g.size.width * min(100,max(0,left))/100) }
    }
   }.frame(height:tight ? 6 : 7)
  }
 }
}
