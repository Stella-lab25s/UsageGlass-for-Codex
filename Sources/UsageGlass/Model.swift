import Foundation
struct Quota: Codable {
 var name: String
 var remaining: Double?
 var reset: Date?
 var note: String
 var windowMinutes: Int?
}
struct ResetCredit: Codable, Identifiable {
 var id: String
 var title: String
 var expiresAt: Date?
 var status: String
 var description: String?
}
struct ResetCredits: Codable {
 var availableCount: Int?
 var credits: [ResetCredit]?
}
struct Snapshot: Codable {
 var tier: String
 var updated: Date?
 var refreshMinutes: Int? = nil
 var quotas: [Quota]
 var credits: String?
 var resetCredits: ResetCredits?
 static let empty = Snapshot(tier: "Not connected", quotas: [Quota(name: "5 小时", note: "Waiting for sync", windowMinutes: 300), Quota(name: "本周", note: "Waiting for sync", windowMinutes: 10080)])
 static let demo = Snapshot(tier: "Pro · 示例", updated: Date(), quotas: [Quota(name: "5 小时", remaining: 87, reset: Date().addingTimeInterval(8820), note: "", windowMinutes: 300), Quota(name: "本周", remaining: 94, reset: Date().addingTimeInterval(259200), note: "", windowMinutes: 10080)])
}
enum Storage {
 static let group = "BQ75P6376H.local.usageglass"
 static func directory() throws -> URL {
  guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
   throw NSError(domain: "UsageGlass", code: 1, userInfo: [NSLocalizedDescriptionKey: "Shared container unavailable. Check App Group signing."])
  }
  try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
  return base
 }
 static func read() throws -> Snapshot {
  let base = try directory()
  return try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: base.appendingPathComponent("snapshot.json")))
 }
 static func load() -> Snapshot { (try? read()) ?? .empty }
 static func loadForWidget() -> Snapshot {
  do {
   let snapshot = try read()
   func percent(_ minutes: Int) -> String {
    guard let value = snapshot.quotas.first(where: { $0.windowMinutes == minutes })?.remaining else { return "—" }
    return String(Int(value.rounded())) + "%"
   }
   let time = snapshot.updated?.formatted(date: .omitted, time: .standard) ?? "—"
   recordWidgetRead("已读取 " + time + " 的数据 · 5 小时剩余 " + percent(300) + " · 每周剩余 " + percent(10080))
   return snapshot
  } catch {
   let ns = error as NSError
   let reason: String
   if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoSuchFileError { reason = "Shared data file is missing" }
   else if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoPermissionError { reason = "Widget cannot access shared data" }
   else { reason = "Shared data read failed（\(ns.code)）" }
   recordWidgetRead(reason)
   return Snapshot(tier: "Sync error", quotas: [Quota(name: "5 小时", note: reason, windowMinutes: 300), Quota(name: "本周", note: reason, windowMinutes: 10080)])
  }
 }
 static func recordWidgetRead(_ status: String) {
  guard let base = try? directory() else { return }
  let message = Date().formatted(date: .omitted, time: .standard) + " · " + status
  try? message.write(to: base.appendingPathComponent("widget-status.txt"), atomically: true, encoding: .utf8)
 }
 static var widgetStatus: String {
  guard let base = try? directory(), let message = try? String(contentsOf: base.appendingPathComponent("widget-status.txt"), encoding: .utf8) else { return "No widget read recorded yet" }
  return message
 }
 static func save(_ snapshot: Snapshot) throws {
  let data = try JSONEncoder().encode(snapshot)
  try data.write(to: directory().appendingPathComponent("snapshot.json"), options: .atomic)
 }
}

enum SyncPolicy {
 static func retryDelay(_ attempt: Int) -> Int? {
  [0: 15, 1: 60][attempt]
 }
 static func stale(_ timestamp: Date?, minutes: Int, now: Date = Date()) -> Bool {
  guard let timestamp else { return true }
  return now.timeIntervalSince(timestamp) >= Double(minutes * 60)
 }
 static func label(_ snapshot: Snapshot, mode: String) -> String {
  func value(_ duration: Int) -> String {
   guard let n = snapshot.quotas.first(where: { $0.windowMinutes == duration })?.remaining else { return "—" }
   return "\(Int(n.rounded()))%"
  }
  switch mode {
  case "仅图标": return ""
  case "每周": return value(10080)
  case "双额度": return value(300) + " · " + value(10080)
  default: return value(300)
  }
 }
}

struct AlertState: Codable {
 var cycle: Date?
 var level = 0
 var low = false
 mutating func update(_ remaining: Double, reset: Date?, warning: Int, critical: Int) -> String? {
  if reset != cycle, let reset {
   cycle = reset
   level = 0
  }
  let next = remaining <= Double(critical) ? 2 : remaining <= Double(warning) ? 1 : 0
  if next == 0 {
   defer { low = false; level = 0 }
   return low ? "额度已恢复" : nil
  }
  low = true
  guard next > level else { return nil }
  level = next
  return next == 2 ? "额度即将用尽" : "额度较低"
 }
}
