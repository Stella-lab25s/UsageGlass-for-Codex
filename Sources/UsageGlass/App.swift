import UserNotifications
private extension Int {
 func nonzero(_ fallback: Int) -> Int { self == 0 ? fallback : self }
}
private let pages = ["用量概览","Token 活动","偏好设置"]
private struct MenuQuota: View {
 @ObservedObject var store: UsageStore
 var body: some View {
  let text = SyncPolicy.label(store.snapshot,mode:store.menuMode)
  HStack(spacing:3) {
   Image(systemName: store.error == nil ? "chart.bar" : "exclamationmark.triangle")
   if !text.isEmpty { Text(text).monospacedDigit() }
  }.help("Codex 剩余额度 · " + store.menuMode)
 }
}
import Charts
import SwiftUI
import AppKit
import WidgetKit
@MainActor final class UsageStore: ObservableObject {
 @Published var menuMode = UserDefaults.standard.string(forKey:"menuMode") ?? "5 小时" {
  didSet { UserDefaults.standard.set(menuMode, forKey:"menuMode") }
 }
 @Published var alerts = UserDefaults.standard.bool(forKey:"alerts") {
  didSet { UserDefaults.standard.set(alerts, forKey:"alerts") }
 }
 @Published var notificationNote = ""
 @Published var warning = UserDefaults.standard.integer(forKey:"warnAt").nonzero(20) {
  didSet { UserDefaults.standard.set(warning, forKey:"warnAt") }
 }
 @Published var critical = UserDefaults.standard.integer(forKey:"criticalAt").nonzero(10) {
  didSet { UserDefaults.standard.set(critical, forKey:"criticalAt") }
 }
 func setAlerts(_ enabled: Bool) {
  alerts = enabled
  notificationNote = ""
  guard enabled else { return }
  Task {
   do {
    let granted = try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])
    guard alerts else { return }
    if !granted {
     alerts = false
     notificationNote = "请在系统设置的通知中允许 UsageGlass 发送通知。"
    } else { notify(snapshot) }
   } catch { alerts = false; notificationNote = error.localizedDescription }
  }
 }
 func notify(_ data: Snapshot) {
  guard alerts, !SyncPolicy.stale(data.updated,minutes: minutes*2) else { return }
  let defaults = UserDefaults.standard
  for q in data.quotas {
   guard let duration = q.windowMinutes, let value = q.remaining else { continue }
   let key = "alert-state-\(duration)"
   var state = defaults.data(forKey:key).flatMap { try? JSONDecoder().decode(AlertState.self,from:$0) } ?? AlertState()
   let event = state.update(value, reset:q.reset, warning:warning, critical:critical)
   defaults.set(try? JSONEncoder().encode(state),forKey:key)
   guard let event else { continue }
   let content = UNMutableNotificationContent()
   content.title = (duration == 300 ? "5 小时" : "每周") + event
   content.body = "Codex 当前剩余 \(Int(value.rounded()))%"
   content.sound = .default
   UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:key, content:content, trigger:nil)) { error in
    if let error { Task { @MainActor in self.notificationNote = error.localizedDescription } }
   }
  }
 }
 var retry: Task<Void,Never>?
 var queued = false
 @Published var retryAt: Date?
 @objc func woke(_ note: Notification) {
  if SyncPolicy.stale(snapshot.updated,minutes:minutes) || error != nil {
   schedule()
   refresh()
  }
 }
 @Published var activityPage = 0
 @Published var daily: [String:Int]?
 @Published var profileEmail: String?
 @Published var theme = UserDefaults.standard.string(forKey: "uiTheme") ?? "跟随系统" {
  didSet { UserDefaults.standard.set(theme, forKey: "uiTheme"); applyTheme() }
 }
 func applyTheme() {
  NSApp.appearance = theme == "深色" ? NSAppearance(named: .darkAqua) : theme == "浅色" ? NSAppearance(named: .aqua) : nil
 }
 @Published var snapshot = Storage.load()
 @Published var refreshing = false
 @Published var error: String?
 @Published var widgetConfigurations = "Checking installed widgets…"
 @Published var demo = false
 @Published var size = CardSize(rawValue: UserDefaults.standard.string(forKey: "panelSize") ?? "") ?? .medium { didSet { UserDefaults.standard.set(size.rawValue, forKey: "panelSize") } }
 @Published var pendingReset: ResetCredit?
 var resetRequestKey: String?
 var lastResetID: String?
 @Published var minutes: Int = UserDefaults.standard.integer(forKey: "refreshMinutes") == 0 ? 15 : UserDefaults.standard.integer(forKey: "refreshMinutes") { didSet { UserDefaults.standard.set(minutes, forKey: "refreshMinutes"); schedule(); refresh() } }
 @Published var binary = UserDefaults.standard.string(forKey: "codexBinary") ?? "" { didSet { UserDefaults.standard.set(binary, forKey: "codexBinary") } }
 func inspectWidgets() {
  WidgetCenter.shared.getCurrentConfigurations { result in
   Task { @MainActor in
    switch result {
    case .success(let infos): self.widgetConfigurations = infos.isEmpty ? "No widgets registered for this app" : infos.map { "\($0.kind) · \($0.family)" }.joined(separator: "；")
    case .failure(let error): self.widgetConfigurations = "Widget query failed: " + error.localizedDescription
    }
   }
  }
 }
 @Published var history: [Snapshot] = []
 var timer: Timer?
 init() { if snapshot.updated != nil { history = [snapshot] }; schedule(); NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke(_:)), name: NSWorkspace.didWakeNotification, object: nil) }
 func schedule() { timer?.invalidate(); timer = Timer.scheduledTimer(withTimeInterval: Double(minutes * 60), repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } } }
 func refresh(resetCredit: ResetCredit? = nil, attempt:Int = 0) {
  guard !refreshing else {
   if resetCredit == nil { queued = true }
   else { error = "正在同步，请稍后再次确认重置。" }
   return
  }
  retry?.cancel()
  retryAt = nil
  refreshing = true; error = nil
  let binary = self.binary
  if let credit = resetCredit, lastResetID != credit.id || resetRequestKey == nil { resetRequestKey = UUID().uuidString; lastResetID = credit.id }
  let requestKey = resetRequestKey
  Task { [self] in
   do {
    let data = try await Task.detached { () throws -> Data in
     let process = Process(); let output = Pipe(); let errors = Pipe()
     process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
     let root = Bundle.main.resourceURL?.appendingPathComponent("fetch_usage.py")
     let script = root.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil } ?? FileManager.default.currentDirectoryPath + "/scripts/fetch_usage.py"
     process.arguments = [script, binary, "--profile"]
     if let credit = resetCredit, let key = requestKey { process.arguments! += ["--consume-reset", credit.id, "--idempotency-key", key] }
     var env = ProcessInfo.processInfo.environment; env["PATH"] = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path + ":/opt/homebrew/bin:/usr/local/bin:" + (env["PATH"] ?? "/usr/bin:/bin"); process.environment = env
     process.standardOutput = output; process.standardError = errors
     try process.run()
     let data = output.fileHandleForReading.readDataToEndOfFile(); let message = errors.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
     guard process.terminationStatus == 0 else { throw NSError(domain: "Sync", code: 1, userInfo: [NSLocalizedDescriptionKey: String(data: message, encoding: .utf8) ?? "Sync failed"]) }
     return data
    }.value
    let details = try JSONSerialization.jsonObject(with: data) as? [String:Any]
    var fresh = try JSONDecoder().decode(Snapshot.self, from: data)
    fresh.refreshMinutes = minutes
    try Storage.save(fresh)
    daily = details?["activity"] as? [String:Int]
    profileEmail = details?["profileEmail"] as? String
    snapshot = fresh
    notify(fresh)
    demo = false
    history = Array(([snapshot] + history.filter { $0.updated != snapshot.updated }).prefix(12)); WidgetCenter.shared.reloadTimelines(ofKind: "UsageGlass.Next")
    if resetCredit != nil { resetRequestKey = nil; lastResetID = nil }
   } catch {
    self.error = (resetCredit == nil ? "" : "重置结果待核实，请先查看最新额度。") + error.localizedDescription
    if let delay = SyncPolicy.retryDelay(attempt), !queued {
     retryAt = Date().addingTimeInterval(Double(delay))
     retry = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(delay)) } catch { return }
      guard !Task.isCancelled else { return }
      self?.refresh(attempt: attempt + 1)
     }
    }
   }
   refreshing = false
   if queued { queued = false; refresh() }
  }
 }
}
class UsageWindow: NSWindow {
 override func performKeyEquivalent(with event: NSEvent) -> Bool {
  if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
     event.charactersIgnoringModifiers == "m", attachedSheet == nil {
   miniaturize(nil)
   return true
  }
  return super.performKeyEquivalent(with: event)
 }
}
final class PanelWindow: UsageWindow {
 private var grab: NSPoint?
 override func sendEvent(_ event: NSEvent) {
  if let grab, event.type == .leftMouseDragged || event.type == .leftMouseUp {
   let cursor = convertPoint(toScreen: event.locationInWindow)
   var next = frame
   next.origin = NSPoint(x: cursor.x - grab.x, y: cursor.y - grab.y)
   if let display = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) {
    let area = display.visibleFrame
    next.origin.x = max(area.minX, min(next.minX, area.maxX - next.width))
    next.origin.y = max(area.minY, min(next.minY, area.maxY - next.height))
   }
   setFrameOrigin(next.origin)
   if event.type == .leftMouseUp {
    self.grab = nil
    saveFrame(usingName: "UsageGlassPanel")
   }
   return
  }
  if event.type == .leftMouseDown, attachedSheet == nil, let bounds = contentView?.bounds {
   let point = event.locationInWindow
   // Leave the settings and refresh controls to SwiftUI.
   let buttonArea = point.x >= bounds.maxX - 54 &&
     (point.y >= bounds.maxY - 48 || point.y <= 52)
   if bounds.contains(point), !buttonArea {
    grab = point
    return
   }
  }
  super.sendEvent(event)
 }
 override var canBecomeKey: Bool { true }
}
@MainActor final class PanelController: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
 nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner,.sound] }
 let store = UsageStore()
 var panel: NSWindow?
 func applicationDidFinishLaunching(_ notification: Notification) { UNUserNotificationCenter.current().delegate = self; store.applyTheme(); UserDefaults.standard.set(false, forKey: "AppleMenuBarVisibleInFullscreen"); store.refresh() }
 func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if preferences?.isMiniaturized == true { openSettings() }; return true }
 func application(_ application: NSApplication, open urls: [URL]) {
  for url in urls where url.scheme == "usageglass" {
   if ["settings","resets"].contains(url.host ?? "") { store.activityPage = 0; openSettings() }
   if url.host == "refresh" { store.refresh() }
  }
 }
 var preferences: NSWindow?
 func windowWillClose(_ notification: Notification) {
  if notification.object as? NSWindow === preferences { NSApp.setActivationPolicy(.accessory) }
 }
 func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
  proposedOptions.subtracting([.hideMenuBar, .hideDock]).union([.autoHideMenuBar, .autoHideDock])
 }
 func openSettings() {
  NSApp.setActivationPolicy(.regular)

  if preferences == nil {
   let w = UsageWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 790), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
   w.delegate = self
   w.collectionBehavior.insert(.fullScreenPrimary)
   w.title = "Codex Usage · 用量与设置"
   w.isReleasedWhenClosed = false
   w.center()
   preferences = w
  }
  if preferences?.isMiniaturized == true { preferences?.deminiaturize(nil) }
  if preferences?.isVisible != true {
   preferences?.contentView = NSHostingView(rootView: StandaloneSettings(store: store))
  }
  preferences?.makeKeyAndOrderFront(nil)
  NSApp.activate(ignoringOtherApps: true)
 }
 func show() {
  if panel == nil {
   let view = NSHostingView(rootView: PanelContent(openSettings: { [weak self] in self?.openSettings() }, store: store))
   view.sizingOptions = [.minSize, .maxSize, .intrinsicContentSize]
   let w = PanelWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: [.borderless, .miniaturizable], backing: .buffered, defer: false)
   w.contentView = view
   w.backgroundColor = .clear
   w.isOpaque = false
   w.hasShadow = false
   w.isReleasedWhenClosed = false
   w.isMovable = true
   w.isMovableByWindowBackground = false
   w.center()
   w.setFrameAutosaveName("UsageGlassPanel")
   panel = w
  }
  if panel?.isMiniaturized == true { panel?.deminiaturize(nil) }
  panel?.makeKeyAndOrderFront(nil)
  NSApp.activate(ignoringOtherApps: true)
 }
}
@main struct UsageGlassApp: App {
 @NSApplicationDelegateAdaptor(PanelController.self) var controller
 var body: some Scene {
  MenuBarExtra {
   Button("显示面板") { controller.show() }
   Button("隐藏面板") { controller.panel?.orderOut(nil) }
   Button("移回屏幕中央") { controller.show(); controller.panel?.center() }
   Divider()
   Button("立即刷新") { controller.store.refresh() }
   PageLinks(store: controller.store, show: controller.openSettings)
   Divider()
   Button("退出") { NSApp.terminate(nil) }
  } label: { MenuQuota(store: controller.store) }.commands {
   CommandMenu("用量") {
    PageLinks(store: controller.store, show: controller.openSettings)
    Button("立即刷新") { controller.store.refresh() }.keyboardShortcut("r")
    Button("重新载入桌面小组件") { WidgetCenter.shared.reloadTimelines(ofKind: "UsageGlass.Next"); controller.store.inspectWidgets() }
    Divider()
    Button("打开 ChatGPT") { NSWorkspace.shared.open(URL(string:"https://chatgpt.com")!) }
   }
   CommandMenu("浮动面板") {
    Button("显示面板") { controller.show() }.keyboardShortcut("2")
    Button("隐藏面板") { controller.panel?.orderOut(nil) }.keyboardShortcut("3")
    Button("移回屏幕中央") { controller.show(); controller.panel?.center() }
   }
  }
 }
}
struct PanelContent: View {
 let openSettings: () -> Void
 @ObservedObject var store: UsageStore
 var body: some View {
  VStack(spacing: 0) {
   UsageCard(snapshot: store.demo ? .demo : store.snapshot, size: store.size, refreshing: store.refreshing, refresh: { store.refresh() }, settings: openSettings)
   if let error = store.error { Text(error).font(.caption).lineLimit(2).frame(width: store.size.width - 30).padding(.bottom, 12).help(error) }
  }.background {
   if store.size == .small {
    RoundedRectangle(cornerRadius: 24).fill(.regularMaterial)
     .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(.primary.opacity(0.09)))
   }
  }.modifier(PanelFinish(small: store.size == .small))


 }
}
struct StandaloneSettings: View {
 @ObservedObject var store: UsageStore
 @State private var profile = false
 private static let logo: NSImage = {
  let image = Bundle.main.url(forResource: "Codex", withExtension: "svg").flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage!
  image.isTemplate = true
  return image
 }()
 private var account: some View {
  Button { profile.toggle() } label: {
   HStack(spacing: 5) {
    Image(systemName: "person.crop.circle").font(.title3)
    Text(store.snapshot.tier.capitalized)
    Image(systemName: "chevron.down").font(.caption2)
   }.contentShape(Rectangle())
  }.buttonStyle(.plain).help("查看账号资料").accessibilityLabel("账号资料 " + store.snapshot.tier.capitalized)
  .popover(isPresented: $profile) {
   VStack(alignment: .leading, spacing: 14) {
    Label("账号资料", systemImage: "person.crop.circle").font(.title3.bold())
    Divider()
    LabeledContent("登录邮箱") { Text(store.profileEmail ?? (store.refreshing ? "正在读取…" : "未获取到邮箱")).textSelection(.enabled) }
    LabeledContent("当前套餐", value: store.snapshot.tier.capitalized)
    Link("管理 ChatGPT 账号 ↗", destination: URL(string:"https://chatgpt.com/#settings/Account")!)
   }.padding(20).frame(width: 350)
  }
 }
 private var appearanceMenu: some View {
  Menu {
   Picker("外观", selection: $store.theme) {
    ForEach(["跟随系统","浅色","深色"], id: \.self) { Text($0).tag($0) }
   }.pickerStyle(.inline)
  } label: {
   Image(systemName: store.theme == "浅色" ? "sun.max" : store.theme == "深色" ? "moon" : "circle.lefthalf.filled")
  }.fixedSize().accessibilityLabel("外观").help("外观 · " + store.theme)
 }
 @State private var diagnostics = false
 private func stamp(_ date: Date, _ pattern: String = "M月d日 HH:mm") -> String {
  let f = DateFormatter()
  f.locale = Locale(identifier: "zh_CN")
  f.dateFormat = pattern
  return f.string(from: date)
 }
 private let mint = Color(red: 0.08, green: 0.59, blue: 0.46)
 var body: some View {
  GeometryReader { geo in
   VStack(spacing: 0) {
    HStack(spacing: geo.size.width < 650 ? 8 : 14) {
     Image(systemName: "chart.bar.fill").foregroundStyle(.white).padding(8).background(mint, in: RoundedRectangle(cornerRadius: 9))
     if geo.size.width >= 650 { Text("Codex Usage").font(.headline) }
     account
     if geo.size.width > 860 {
      Text("每 " + String(store.minutes) + " 分钟自动刷新").foregroundStyle(.secondary)
     }
     Spacer()
     appearanceMenu
     Button { store.refresh() } label: {
      Label(store.refreshing ? "同步中…" : "立即刷新", systemImage: "arrow.clockwise")
     }.keyboardShortcut("r").disabled(store.refreshing)
     Menu("窗口") {
      Button("最小化") { NSApp.keyWindow?.miniaturize(nil) }.keyboardShortcut("m")
      Button("放大或还原") { NSApp.keyWindow?.zoom(nil) }
      Button("切换全屏") { NSApp.keyWindow?.toggleFullScreen(nil) }
      Divider()
      Link("打开 ChatGPT", destination: URL(string:"https://chatgpt.com")!)
     }.fixedSize()
     Button("完成") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w").buttonStyle(.borderedProminent).tint(mint)
    }.padding(.horizontal, geo.size.width < 600 ? 12 : 26).frame(height: 62).background(.regularMaterial)
    ZStack {
     ForEach(0..<3, id: \.self) { activity in
      let active = store.activityPage == activity
      page(activity, width: geo.size.width)
       .opacity(active ? 1 : 0)
       .offset(x: active || reducePageMotion ? 0 : (activity > store.activityPage ? 12 : -12))
       .allowsHitTesting(active)
       .accessibilityHidden(!active)
       .animation(reducePageMotion ? nil : .smooth(duration: 0.23), value: active)
     }
    }.clipped()
     .overlay(alignment: .top) {
      GlassPageChoices(activity: $store.activityPage).padding(.top, 9)
     }
   }
  }.background(LinearGradient(colors: [mint.opacity(0.09), Color.indigo.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing).background(Color(nsColor: .windowBackgroundColor)))
   .frame(minWidth: 470, idealWidth: 980, minHeight: 380, idealHeight: 660)
   .environment(\.locale, Locale(identifier: "zh_CN"))
   .alert("使用一次重置机会？", isPresented: Binding(get: { store.pendingReset != nil }, set: { if !$0 { store.pendingReset = nil } })) {
    Button("取消", role: .cancel) { store.pendingReset = nil }
    Button("确认重置", role: .destructive) { let credit = store.pendingReset; store.pendingReset = nil; if let credit { store.refresh(resetCredit: credit) } }
   } message: { Text("将消耗一次重置机会，具体可重置的额度由账户服务决定。") }
   .task { store.inspectWidgets() }
 }
 @Environment(\.accessibilityReduceMotion) private var reducePageMotion
 private func page(_ activity: Int, width: CGFloat) -> some View {
    ScrollView {
     VStack(alignment: .leading, spacing: 24) {
      VStack(alignment: .leading, spacing: 7) {
       Greeting()
       HStack(alignment: .center, spacing: 8) {
       Image(nsImage: Self.logo).resizable().scaledToFit().frame(width: 34, height: 34).foregroundStyle(.primary).accessibilityLabel("Codex")
       Text(pages[activity]).font(.system(size: 26, weight: .bold)).fixedSize()
       Spacer()
       Text(store.snapshot.updated.map { "上次刷新 " + stamp($0, "M月d日 HH:mm:ss") } ?? "尚未同步").foregroundStyle(.secondary).monospacedDigit()
      }
      }
      if let error = store.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
      if let next = store.retryAt { Text("预计重试 " + stamp(next, "HH:mm:ss")).foregroundStyle(.secondary) }
      if activity == 1 {
       ActivityPage(days: store.daily).equatable()
      } else {
      if activity == 0 {
        block("剩余额度", "gauge.with.dots.needle.67percent") {
         quota(300, "5 小时", mint)
         Divider()
         quota(10080, "每周", .indigo)
         Divider()
         HStack {
          Text("已用额度").foregroundStyle(.secondary)
          Spacer()
          ForEach([300,10080], id: \.self) { n in
           if let value = store.snapshot.quotas.first(where: { $0.windowMinutes == n })?.remaining {
            Text((n == 300 ? "5 小时 " : "每周 ") + String(Int((100-value).rounded())) + "%").bold()
           }
          }
         }
        }
        resets
        records
      } else {
       let layout = width >= 860 ? AnyLayout(HStackLayout(alignment:.top,spacing:24)) : AnyLayout(VStackLayout(spacing:20))
       layout {
       VStack(spacing:20) {
        block("外观与菜单栏", "menubar.rectangle") {
         Picker("界面外观",selection:$store.theme) {
          ForEach(["跟随系统","浅色","深色"],id: \.self) { Text($0).tag($0) }
         }
         Picker("菜单栏剩余",selection:$store.menuMode) {
          ForEach(["5 小时","每周","双额度","仅图标"],id: \.self) { Text($0).tag($0) }
         }
         Text("双额度按 5 小时、每周的顺序显示。").foregroundStyle(.secondary)
        }
        block("额度提醒","bell") {
         Toggle("低额度与恢复通知",isOn:Binding(get:{store.alerts},set:store.setAlerts)).toggleStyle(.switch)
         Stepper("低额度提醒  \(store.warning)%",value:$store.warning,in:(store.critical+5)...90,step:5)
         Stepper("紧急提醒  \(store.critical)%",value:$store.critical,in:5...(store.warning-5),step:5)
         Text("两个周期独立提醒，剩余额度回升至低额度阈值以上时通知。").foregroundStyle(.secondary)
         if !store.notificationNote.isEmpty { Text(store.notificationNote).foregroundStyle(.orange) }
        }
       }
       VStack(spacing:20) {
        block("自动刷新", "arrow.triangle.2.circlepath") {
         Picker("刷新间隔", selection: $store.minutes) {
          ForEach([5,15,30,60], id: \.self) { Text("\($0) 分钟").tag($0) }
         }.pickerStyle(.segmented).labelsHidden()
         Text("应用每 \(store.minutes) 分钟获取一次用量。桌面小组件的显示时间由 macOS 调度。").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
         Divider()
         TimelineView(.periodic(from: .now, by: 5)) { _ in
          if let next = store.timer?.fireDate {
           HStack { Label("预计下次刷新", systemImage: "clock"); Spacer(); Text(stamp(next, "HH:mm:ss")).monospacedDigit().bold() }
          }
         }
         Button {
          withAnimation(.easeInOut(duration: 0.16)) { diagnostics.toggle() }
          if diagnostics { store.inspectWidgets() }
         } label: {
          HStack {
           Label("小组件状态", systemImage: "square.grid.2x2")
           Spacer()
           Text(diagnostics ? "收起" : "展开").foregroundStyle(.secondary)
           Image(systemName: diagnostics ? "chevron.up" : "chevron.down")
          }.contentShape(Rectangle())
         }.buttonStyle(.plain)
         if diagnostics {
          VStack(alignment: .leading, spacing: 8) {
           Text(store.widgetConfigurations.replacingOccurrences(of: "UsageGlass.Next · systemMedium", with: "桌面小组件 · 中号"))
           TimelineView(.periodic(from: .now, by: 3)) { _ in Text(Storage.widgetStatus).fixedSize(horizontal: false, vertical: true) }
           Button("重新载入小组件") { WidgetCenter.shared.reloadTimelines(ofKind: "UsageGlass.Next"); store.inspectWidgets() }
          }.textSelection(.enabled).padding(.top, 8)
         }
        }
        block("浮动面板", "macwindow") {
         Picker("面板大小", selection: $store.size) {
          Text("小").tag(CardSize.small); Text("中").tag(CardSize.medium); Text("大").tag(CardSize.large)
         }.pickerStyle(.segmented)
         Toggle("在浮动面板预览示例数据", isOn: $store.demo).toggleStyle(.switch)
         Divider()
         Text("Codex CLI 路径").font(.subheadline)
         TextField("留空时自动查找", text: $store.binary).textFieldStyle(.roundedBorder)
        }
       }
      }
      }
      }
     }.frame(maxWidth: 1320).padding(width < 600 ? 18 : 36).frame(maxWidth: .infinity)
    }.contentMargins(.top, 48, for: .scrollContent).mask {
     VStack(spacing: 0) {
      LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 58)
      Color.black
     }
    }
 }
 private func block<C: View>(_ title: String, _ icon: String, @ViewBuilder content: () -> C) -> some View {
  VStack(alignment: .leading, spacing: 17) {
   HStack { Image(systemName: icon).foregroundStyle(mint); Text(title).font(.system(size: 16, weight: .semibold)) }
   content()
  }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
   .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
   .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.07)))
 }
 private func quota(_ minutes: Int, _ title: String, _ color: Color) -> some View {
  let q = store.snapshot.quotas.first { $0.windowMinutes == minutes }
  return VStack(alignment: .leading, spacing: 9) {
   HStack(alignment: .firstTextBaseline) {
    Text(title).font(.headline); Spacer()
    Text(q?.remaining.map { "\(Int($0.rounded()))%" } ?? "—").font(.system(size: 30, weight: .semibold, design: .rounded)).foregroundStyle(color)
   }
   if let value = q?.remaining {
    GeometryReader { g in
     Capsule().fill(color.opacity(0.13)).overlay(alignment: .leading) {
      Capsule().fill(color).frame(width: g.size.width * max(0,min(100,value))/100)
     }
    }.frame(height: 9)
   }
   if let reset = q?.reset {
    HStack {
     Text(stamp(reset) + " 重置")
     Spacer()
     if reset > Date() { Text(reset, style: .timer).monospacedDigit().multilineTextAlignment(.trailing).help("距离额度重置的时间") }
    }.foregroundStyle(.secondary)
   }
  }
 }
 private var records: some View {
  block("近期同步记录", "clock.arrow.2.circlepath") {
   HStack(spacing: 26) {
    Text("同步时间").frame(width: 105, alignment: .leading)
    Text("5 小时剩余").frame(maxWidth: .infinity, alignment: .leading)
    Text("每周剩余").frame(maxWidth: .infinity, alignment: .leading)
   }.foregroundStyle(.secondary)
   if store.history.isEmpty { Text("等待首次成功同步").foregroundStyle(.secondary) }
   ForEach(store.history.indices, id: \.self) { i in
    let row = store.history[i]
    HStack(spacing: 26) {
     Text(row.updated.map { stamp($0, "MM-dd HH:mm:ss") } ?? "—").font(.caption).monospacedDigit().frame(width: 105, alignment: .leading)
     ForEach([300,10080], id: \.self) { n in
      HStack(spacing: 8) {
       if let value = row.quotas.first(where: { $0.windowMinutes == n })?.remaining {
        Text(String(Int(value.rounded())) + "%")
         .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
         .frame(width: 42, alignment: .leading)
        ProgressView(value: max(0,min(100,value)), total: 100).tint(n == 300 ? mint : .indigo)
       } else { Text("—") }
      }.frame(maxWidth: .infinity, alignment: .leading)
     }
    }
   }
   Text("显示启动时的缓存和本次运行的成功同步记录，最多 12 条。").font(.caption).foregroundStyle(.secondary)
  }
 }
 private var resets: some View {
  block("额度重置", "clock.arrow.circlepath") {
   Text(store.snapshot.resetCredits?.availableCount.map { "可用 \($0) 次" } ?? "账户暂未提供可用次数").foregroundStyle(.secondary)
   ForEach(store.snapshot.resetCredits?.credits ?? []) { credit in
    HStack {
     VStack(alignment: .leading, spacing: 5) {
      Text(credit.title == "Full reset (Weekly + 5 hr)" ? "每周与 5 小时额度" : credit.title)
      if let expiry = credit.expiresAt { Text(stamp(expiry) + " 到期").font(.caption).foregroundStyle(.secondary) }
     }
     Spacer()
     Button("使用重置…") { store.pendingReset = credit }
      .disabled(store.refreshing || credit.status != "available" || (credit.expiresAt.map { $0 <= Date() } ?? false))
    }
   }
  }
 }
}


private struct Greeting: View {
 @Environment(\.accessibilityReduceMotion) private var reduceMotion
 @State private var visibleCount = 0
 private let message = "Hi，美杉！"
 var body: some View {
  HStack(spacing: 0) {
   ForEach(Array(message.enumerated()), id: \.offset) { index, letter in
    Text(String(letter)).opacity(reduceMotion || index < visibleCount ? 1 : 0)
   }
  }
  .font(.system(size: 18, weight: .medium, design: .rounded))
  .foregroundStyle(.secondary)
  .accessibilityElement(children: .ignore).accessibilityLabel(message)
  .task {
   guard !reduceMotion else { visibleCount = message.count; return }
   for n in 1...message.count {
    do { try await Task.sleep(for: .milliseconds(n == 1 ? 170 : 115)) } catch { return }
    withAnimation(.easeOut(duration: 0.18)) { visibleCount = n }
   }
  }
 }
}

private struct PanelFinish: ViewModifier {
 let small: Bool
 @ViewBuilder func body(content: Content) -> some View {
  if small { content.clipShape(RoundedRectangle(cornerRadius: 24)) }
  else { content.modifier(GlassSurface()) }
 }
}

private struct PageLinks: View {
 @ObservedObject var store: UsageStore
 let show: () -> Void
 var body: some View {
  ForEach(0..<3, id: \.self) { page in
   Button {
    store.activityPage = page
    show()
   } label: {
    Label(pages[page], systemImage: store.activityPage == page ? "checkmark" : ["gauge.medium","calendar","gearshape"][page])
   }.keyboardShortcut([KeyEquivalent("1"),KeyEquivalent("4"),KeyEquivalent(",")][page])
  }
 }
}

private struct ActivityPage: View, Equatable {
 static func == (lhs: Self, rhs: Self) -> Bool { lhs.days == rhs.days }
 let days: [String:Int]?
 @State private var mode = 0
 @State private var hover: Int?
 @Environment(\.accessibilityReduceMotion) private var reduceMotion
 @Environment(\.colorScheme) private var scheme
 private var calendar: Calendar {
  var cal = Calendar(identifier: .gregorian)
  cal.firstWeekday = 2
  return cal
 }
 private struct Point: Identifiable {
  let id: Date
  let value: Int
  let total: Int
 }
 private var points: [Point] {
  let formatter = DateFormatter()
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.dateFormat = "yyyy-MM-dd"
  let today = calendar.startOfDay(for: Date())
  var sum = 0
  return (-364...0).map { offset in
   let date = calendar.date(byAdding: .day, value: offset, to: today)!
   let count = days?[formatter.string(from: date)] ?? 0
   sum += count
   return Point(id: date, value: count, total: sum)
  }
 }
 var body: some View {
  if let days, !days.isEmpty {
   let data = points
   let peak = data.map(\.value).max() ?? 0
   VStack(alignment: .leading, spacing: 24) {
    HStack {
     metric("近一年 Token",data.last?.total ?? 0)
     Divider()
     metric("单日峰值",peak)
     Divider()
     metric("活跃天数",data.filter { $0.value > 0 }.count)
    }.fixedSize(horizontal: false, vertical: true)
    Divider()
    HStack(spacing: 16) {
     Text("Token 活动").font(.headline)
     Spacer()
     ForEach(0..<3,id: \.self) { i in
      Button(["每天","每周","累计总量"][i]) {
       hover = nil
       mode = i
      }.buttonStyle(.plain).fontWeight(mode == i ? .bold : .medium)
       .foregroundStyle(mode == i ? .primary : .secondary)
       .accessibilityAddTraits(mode == i ? .isSelected : [])
     }
    }
    grid(data, peak)
   }.padding(22).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:18))
  } else {
   Text(days == nil ? "等待用量同步，暂未读取到本机记录。" : "暂无本机 Token 记录。")
  }
 }
 private func metric(_ name:String,_ value:Int) -> some View {
  VStack(spacing: 6) {
   Text(value.formatted()).font(.system(size:24,weight:.semibold,design:.rounded)).lineLimit(1).minimumScaleFactor(0.5)
   Text(name).foregroundStyle(.secondary)
  }.frame(maxWidth:.infinity)
 }
 private func shade(_ ratio: Double) -> Color {
  if ratio <= 0 { return .primary.opacity(0.065) }
  let palette: [Color] = [
   Color(red:0.78,green:0.89,blue:1),
   Color(red:0.39,green:0.70,blue:1),
   Color(red:0.03,green:0.52,blue:0.98),
   Color(red:0.01,green:0.29,blue:0.58)]
  let index = ratio < 0.06 ? 0 : ratio < 0.27 ? 1 : ratio < 0.68 ? 2 : 3
  return palette[index]
 }
 private func grid(_ data:[Point],_ peak:Int) -> some View {
  let pad = (calendar.component(.weekday,from:data[0].id)+5)%7
  let weeks = (data.count + pad + 6)/7
  let chunks = (0..<weeks).map { w in Array(data[max(0,w*7-pad)..<min(data.count,w*7-pad+7)]) }
  let sums = chunks.map { $0.reduce(0){ $0 + $1.value } }
  let values = mode == 0 ? data.map(\.value) : mode == 1 ? sums : chunks.map { $0.last?.total ?? 0 }
  let maxValue = Double(max(1,values.max() ?? peak))
  let colors = (0..<(weeks*7)).map { i -> Color in
   let index = mode == 0 ? i-pad : i/7
   guard values.indices.contains(index) else { return .clear }
   let ratio = Double(values[index])/maxValue
   let filled = mode == 0 || (6-i%7) < Int(ceil(7*ratio))
   return shade(filled ? ratio : 0)
  }
  return GeometryReader { proxy in
   let step = proxy.size.width / CGFloat(weeks)
   ZStack(alignment:.topLeading) {
    HeatCells(colors:colors,columns:weeks,selected:hover,reduce:reduceMotion)
     .id(mode)
     .frame(width:proxy.size.width,height:step*7)
     .contentShape(Rectangle())
     .onContinuousHover { phase in
      switch phase {
      case .active(let pt):
       let i = Int(pt.x/step)*7 + min(6,Int(pt.y/step))
       hover = colors.indices.contains(i) && (mode != 0 || data.indices.contains(i-pad)) ? i : nil
      case .ended: hover = nil
      }
     }
    ForEach(0..<weeks,id: \.self) { w in
     let date = chunks[w][0].id
     let month = calendar.component(.month,from:date)
     if calendar.component(.day,from:date) <= 7 && (step > 10 || month%2 == 0) {
      Text("\(month)月").font(.caption).foregroundStyle(.secondary).fixedSize()
       .offset(x:min(proxy.size.width-26,step*CGFloat(w)),y:step*7+7)
     }
    }
    if let i = hover, colors.indices.contains(i) {
     let w = i/7
     let index = mode == 0 ? i-pad : w
     if values.indices.contains(index) {
      VStack(alignment:.leading,spacing:3) {
       Text(caption(data, chunks[w], index)).font(.caption)
       Text(values[index].formatted()+" Token").font(.system(size:12,weight:.semibold)).monospacedDigit()
      }.fixedSize().padding(.horizontal,12).padding(.vertical,8)
       .foregroundStyle(.white).background(.black.opacity(0.90),in:RoundedRectangle(cornerRadius:12))
       .frame(width:190)
       .position(x:min(proxy.size.width-95,max(95,(CGFloat(w)+0.5)*step)),y:CGFloat(i%7)*step-28)
       .allowsHitTesting(false)
     }
    }
   }
  }.aspectRatio(CGFloat(weeks)/7,contentMode:.fit).padding(.bottom,25)
   .accessibilityElement(children: .ignore).accessibilityLabel("Token 活动图")
   .accessibilityValue("合计 " + String(data.last?.total ?? 0))
 }
 private func caption(_ data:[Point],_ week:[Point],_ index:Int) -> String {
  let f = DateFormatter()
  f.dateFormat = "M月d日"
  if mode == 0 { return f.string(from:data[index].id) }
  let end = f.string(from:week.last!.id)
  return mode == 1 ? f.string(from:week.first!.id) + " – " + end : "累计至 " + end
 }
}
private struct HeatCells: View {
 let colors:[Color]
 let columns:Int
 let selected:Int?
 let reduce:Bool
 @State private var appeared = false
 var body: some View {
  AnimatedCells(colors: colors, columns: columns, selected: selected, phase: appeared || reduce ? 1 : 0)
   .onAppear { withAnimation(reduce ? nil : .linear(duration:0.56)) { appeared = true } }
   .transition(.asymmetric(insertion:.identity,removal:.opacity.animation(reduce ? nil : .easeOut(duration:0.13))))
 }
}
private struct AnimatedCells: View, Animatable {
 let colors:[Color]
 let columns:Int
 let selected:Int?
 var phase:Double
 var animatableData:Double { get { phase } set { phase = newValue } }
 var body: some View {
  Canvas { context,size in
   let step = size.width / CGFloat(columns)
   for i in colors.indices {
    let x = i/7, y = i%7
    let delay = Double(x)/Double(columns)*0.57 + Double(6-y)*0.017
    let t = min(1,max(0,(phase-delay)/0.32))
    let k = 1 - pow(1-t,3)
    let side = step * (selected == i ? 0.95 : 0.79) * k
    let rect = CGRect(x:(CGFloat(x)+0.5)*step-side/2,y:(CGFloat(y)+0.5)*step-side/2,width:side,height:side)
    let path = Path(roundedRect:rect,cornerRadius:side*0.29)
    context.opacity = t
    context.fill(path,with:.color(colors[i]))
    if i == selected { context.stroke(path,with:.color(.primary.opacity(0.55)),lineWidth:1) }
   }
  }
 }
}

private struct GlassPageChoices: View {
 @Binding var activity: Int
 private let tabWidth: CGFloat = 108
 private let gap: CGFloat = 5
 @Environment(\.accessibilityReduceMotion) private var reduceMotion
 @State private var hovering: Int?
 var body: some View {
  HStack(spacing: gap) {
   ForEach(0..<3, id: \.self) { page in
    let selected = activity == page
    Button { activity = page } label: {
     Text(pages[page])
      .font(.system(size: 13, weight: selected ? .semibold : .medium))
      .foregroundStyle(selected || hovering == page ? Color.primary : Color.secondary)
      .frame(width: tabWidth, height: 34)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .background {
     if !selected && hovering == page {
      Capsule().fill(.primary.opacity(0.055))
     }
    }
    .onHover { inside in
     if inside { hovering = page } else if hovering == page { hovering = nil }
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
   }
  }
  .background(alignment: .leading) {
   Capsule().fill(.clear)
    .frame(width: tabWidth, height: 34)
    .glassEffect(.regular.tint(Color.mint.opacity(0.18)), in: Capsule())
    .offset(x: CGFloat(activity) * (tabWidth + gap))
    .allowsHitTesting(false)
  }
  .animation(reduceMotion ? nil : .smooth(duration: 0.31), value: activity)
 }
}
